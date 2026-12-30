-- Tarefas diárias das despesas recorrentes: cada recorrente é processada numa só
-- transação, com a linha trancada. Ou fica tudo feito, ou nada.
-- Compatível com as funções publicadas hoje: aplicar antes do deploy das novas.
-- Não altera políticas RLS nem depende de outras migrations.

begin;

-- Se outra operação estiver a usar as tabelas, desiste em vez de bloquear a app.
set local lock_timeout = '5s';

-- As funções correm com as permissões da service role, incluindo trancar linhas.
do $$
declare
  v record;
begin
  for v in
    select t, p from (values
      ('recurring_expenses', 'SELECT'), ('recurring_expenses', 'UPDATE'),
      ('couple_recurring_expenses', 'SELECT'), ('couple_recurring_expenses', 'UPDATE'),
      ('couples', 'SELECT'), ('couples', 'UPDATE'),
      ('expenses', 'SELECT'), ('expenses', 'INSERT'),
      ('couple_expenses', 'SELECT'), ('couple_expenses', 'INSERT'),
      ('notifications', 'INSERT')) as x (t, p)
  loop
    if not has_table_privilege('service_role', 'public.' || v.t, v.p) then
      raise exception 'A service role não tem % em public.%', v.p, v.t;
    end if;
  end loop;
end $$;

-- Último dia em que a tarefa tratou a recorrente. Garante no máximo uma despesa por
-- dia, também nas recorrentes com várias datas em atraso.
alter table public.recurring_expenses add column if not exists ultima_execucao date;
alter table public.couple_recurring_expenses add column if not exists ultima_execucao date;

-- Não alteram nada (false). Falham já aqui se faltar uma coluna ou se os tipos não
-- forem compatíveis com o que as funções vão comparar e escrever.
insert into public.expenses (user_id, descricao, valor, cat, subcat, tipo, data, world)
select r.user_id, r.descricao, r.valor, r.cat, coalesce(r.subcat, ''), r.tipo, current_date, r.world
from public.recurring_expenses r
where false and r.id = 0::bigint and r.ativa and r.proxima_data::date = current_date and exists (
  select 1 from public.expenses e
  where e.user_id = r.user_id and e.descricao = r.descricao and e.data = current_date
    and e.valor = r.valor and e.world = r.world);

insert into public.couple_expenses
  (couple_id, created_by, descricao, valor, cat, subcat, tipo, data, split_user1, split_user2, pago_por, liquidado)
select r.couple_id, c.user1_id, r.descricao, r.valor, r.cat, '', r.tipo, current_date,
       r.split_user1::numeric, r.split_user2::numeric, c.user1_id, r.liquidado_auto
from public.couple_recurring_expenses r
join public.couples c on c.id = r.couple_id and c.status = 'active'
where false and r.id = 0::bigint and r.ativa and r.proxima_data::date = current_date and exists (
  select 1 from public.couple_expenses e
  where e.couple_id = r.couple_id and e.descricao = r.descricao
    and e.data = current_date and e.valor = r.valor);

insert into public.expenses
  (user_id, descricao, valor, cat, subcat, data, tipo, world, from_couple, couple_expense_id)
select m.user_id, r.descricao, m.valor, r.cat, '👫 Casal', current_date,
       coalesce(nullif(r.tipo, ''), 'necessidade'), 'pessoal', true, e.id
from public.couple_recurring_expenses r
join public.couples c on c.id = r.couple_id
join public.couple_expenses e on e.couple_id = c.id
cross join lateral (values (c.user1_id, r.split_user1::numeric), (c.user2_id, r.split_user2::numeric)) as m (user_id, valor)
where false;

insert into public.notifications (user_id, couple_id, tipo, mensagem, lida)
select c.user1_id, c.id, 'recorrente_auto', ''::text, false from public.couples c where false;

update public.recurring_expenses set proxima_data = current_date where false;
update public.couple_recurring_expenses set proxima_data = current_date where false;

-- ---------- Recorrentes pessoais ----------
-- p_due é a data que a tarefa leu. Se outra chamada já avançou a recorrente, a data
-- deixou de ser essa e não há nada a fazer.
create or replace function public.process_recurring_expense(
  p_id bigint, p_due date, p_today date, p_next date)
returns text
language plpgsql
set search_path = ''
as $$
declare
  r public.recurring_expenses;
  v_exists boolean;
begin
  -- Uma data que não avança criaria uma despesa nova todos os dias.
  if p_next is null or p_next <= p_due then
    raise exception 'Next date must be after due date' using errcode = '22023';
  end if;

  select * into r from public.recurring_expenses
  where id = p_id and ativa and proxima_data::date = p_due and p_due <= p_today
    and ultima_execucao is distinct from p_today
  for update;
  if not found then
    return 'skipped';
  end if;

  -- Já registada hoje, por exemplo à mão na app: só avança a data.
  select exists (
    select 1 from public.expenses e
    where e.user_id = r.user_id and e.descricao = r.descricao and e.data = p_today
      and e.valor = r.valor and e.world = r.world
  ) into v_exists;

  if not v_exists then
    insert into public.expenses (user_id, descricao, valor, cat, subcat, tipo, data, world)
    values (r.user_id, r.descricao, r.valor, r.cat, coalesce(r.subcat, ''), r.tipo, p_today, r.world);
  end if;

  update public.recurring_expenses
  set proxima_data = p_next, ultima_execucao = p_today
  where id = r.id;

  return case when v_exists then 'already_registered' else 'created' end;
end;
$$;

-- ---------- Recorrentes do casal ----------
create or replace function public.process_couple_recurring_expense(
  p_id bigint, p_due date, p_today date, p_next date, p_mensagem text)
returns text
language plpgsql
set search_path = ''
as $$
declare
  r public.couple_recurring_expenses;
  c public.couples;
  v_expense_id public.couple_expenses.id%type;
  v_valor numeric;
  v_split1 numeric;
  v_split2 numeric;
  v_result text := 'created';
begin
  if p_next is null or p_next <= p_due then
    raise exception 'Next date must be after due date' using errcode = '22023';
  end if;

  select * into r from public.couple_recurring_expenses
  where id = p_id and ativa and proxima_data::date = p_due and p_due <= p_today
    and ultima_execucao is distinct from p_today
  for update;
  if not found then
    return 'skipped';
  end if;

  -- Sem casal ativo não há quem tenha aceitado estas despesas.
  select * into c from public.couples where id = r.couple_id and status = 'active' for share;
  if not found then
    return 'skipped';
  end if;

  if exists (
    select 1 from public.couple_expenses e
    where e.couple_id = r.couple_id and e.descricao = r.descricao
      and e.data = p_today and e.valor = r.valor
  ) then
    v_result := 'already_registered';
  else
    v_valor := r.valor;
    -- Parte vazia ou zero conta como metade, como a app e a tarefa já faziam.
    v_split1 := coalesce(nullif(r.split_user1::numeric, 0), v_valor / 2);
    v_split2 := coalesce(nullif(r.split_user2::numeric, 0), v_valor / 2);

    insert into public.couple_expenses
      (couple_id, created_by, descricao, valor, cat, subcat, tipo, data, split_user1, split_user2, pago_por, liquidado)
    values
      (r.couple_id, c.user1_id, r.descricao, r.valor, r.cat, '', r.tipo, p_today, v_split1, v_split2, c.user1_id, r.liquidado_auto)
    returning id into v_expense_id;

    -- Como insert_couple_expense: sempre a cópia de user1, e a de user2 só se existir.
    -- Se uma cópia falhar, a despesa conjunta também é desfeita.
    if r.liquidado_auto then
      insert into public.expenses
        (user_id, descricao, valor, cat, subcat, data, tipo, world, from_couple, couple_expense_id)
      select m.user_id, r.descricao, m.valor, r.cat, '👫 Casal', p_today,
             coalesce(nullif(r.tipo, ''), 'necessidade'), 'pessoal', true, v_expense_id
      from (values (1, c.user1_id, v_split1), (2, c.user2_id, v_split2)) as m (membro, user_id, valor)
      where m.membro = 1 or m.user_id is not null;
    end if;

    -- Um aviso que falha não pode impedir o registo da despesa.
    begin
      insert into public.notifications (user_id, couple_id, tipo, mensagem, lida)
      select u, r.couple_id, 'recorrente_auto', p_mensagem, false
      from unnest(array[c.user1_id, c.user2_id]) as u
      where u is not null;
    exception when others then
      v_result := 'created_without_notification';
    end;
  end if;

  update public.couple_recurring_expenses
  set proxima_data = p_next, ultima_execucao = p_today
  where id = r.id;

  return v_result;
end;
$$;

-- O Supabase dá EXECUTE a anon e authenticated por omissão, por isso não basta
-- revogar a PUBLIC. Só as Edge Functions, com a service role, podem executar.
revoke all on function public.process_recurring_expense(bigint, date, date, date) from public, anon, authenticated;
revoke all on function public.process_couple_recurring_expense(bigint, date, date, date, text) from public, anon, authenticated;
grant execute on function public.process_recurring_expense(bigint, date, date, date) to service_role;
grant execute on function public.process_couple_recurring_expense(bigint, date, date, date, text) to service_role;

-- A API passa a conhecer já as funções novas.
notify pgrst, 'reload schema';

commit;
