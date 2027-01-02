-- Segurança do modo casal, passo 1 de 2.
-- Compatível com a versão da app que está publicada hoje: pode ser aplicada antes
-- de publicar a nova. O passo 2 fecha o que a versão antiga ainda usa.
-- O ficheiro corre numa só transação: se alguma verificação falhar, nada muda.

begin;

-- Se outra operação estiver a usar as tabelas, desiste em vez de bloquear a app.
set local lock_timeout = '5s';

-- ---------- Verificações prévias ----------
do $$
declare
  t text;
begin
  foreach t in array array['couples', 'couple_expenses', 'couple_recurring_expenses', 'expenses', 'recurring_expenses'] loop
    if to_regclass('public.' || t) is null then
      raise exception 'Falta a tabela public.%', t;
    end if;
    if not (select relrowsecurity from pg_class where oid = to_regclass('public.' || t)) then
      raise exception 'RLS desligado em public.%: rever as políticas antes de continuar', t;
    end if;
  end loop;

  -- Esta migration remove allow_couple_expense_insert. Tem de existir outra regra
  -- que deixe cada pessoa criar as suas despesas.
  if not exists (
    select 1 from pg_policy
    where polrelid = 'public.expenses'::regclass
      and polpermissive
      and polcmd in ('a', '*')
      and polname <> 'allow_couple_expense_insert'
      and (0 = any (polroles) or 'authenticated'::regrole = any (polroles))
  ) then
    raise exception 'Sem allow_couple_expense_insert, ninguém conseguiria criar despesas pessoais';
  end if;
end $$;

-- Não insere nada (where false). Falha já aqui se faltar uma coluna ou se os tipos
-- não forem compatíveis com o que sync_couple_expense vai inserir.
insert into public.expenses
  (user_id, descricao, valor, cat, subcat, data, tipo, world, from_couple, couple_expense_id)
select m.user_id, e.descricao, m.valor, e.cat, '👫 Casal', e.data,
       coalesce(nullif(e.tipo, ''), 'necessidade'), 'pessoal', true, e.id
from public.couple_expenses e
join public.couples c on c.id = e.couple_id
cross join lateral (values (c.user1_id, e.split_user1), (c.user2_id, e.split_user2)) as m (user_id, valor)
where false;

-- ---------- Quem é membro ativo de um casal ----------
-- Fica num schema que a API não expõe. SECURITY DEFINER para não depender das
-- políticas de couples; só responde sobre o próprio utilizador.
create schema if not exists private;
revoke all on schema private from public;
grant usage on schema private to anon, authenticated;

create or replace function private.is_active_couple_member(p_couple_id public.couples.id%type)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.couples c
    where c.id = p_couple_id
      and c.status = 'active'
      and (select auth.uid()) in (c.user1_id, c.user2_id)
  );
$$;
revoke all on function private.is_active_couple_member from public;
grant execute on function private.is_active_couple_member to anon, authenticated;

-- Email atual e confirmado de quem chama, lido de auth.users. O email dentro da
-- sessão não serve: pode estar desatualizado ou por confirmar.
create or replace function private.current_email()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select lower(u.email)
  from auth.users u
  where u.id = (select auth.uid())
    and u.email_confirmed_at is not null;
$$;
revoke all on function private.current_email from public;
grant execute on function private.current_email to anon, authenticated;

-- ---------- couples: ninguém fica num casal sem aceitar ----------
-- Sem isto, um atacante criava um casal "ativo" com o user2_id da vítima e
-- passava em qualquer verificação de pertença.
create or replace function private.guard_couples()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_email text;
begin
  -- Só limita pedidos da app. Service role e SQL Editor não são afetados.
  if coalesce(auth.jwt() ->> 'role', current_user::text) not in ('anon', 'authenticated') then
    return new;
  end if;

  if v_uid is null then
    raise exception 'Authentication required' using errcode = 'PT401';
  end if;

  v_email := private.current_email();
  if v_email is null then
    raise exception 'Confirmed email required' using errcode = 'PT403';
  end if;

  if tg_op = 'INSERT' then
    if new.user1_id is distinct from v_uid
       or lower(new.user1_email) is distinct from v_email
       or new.user2_id is not null
       or new.status is distinct from 'pending'
       -- Guardado sempre em minúsculas e sem espaços, para bater certo com auth.users.
       or coalesce(new.user2_email, '') = ''
       or new.user2_email is distinct from lower(btrim(new.user2_email))
       or new.user2_email = v_email then
      raise exception 'Invalid couple invite' using errcode = 'PT403';
    end if;
    new.created_at := now();
    return new;
  end if;

  -- Numa alteração só podem mudar user2_id e status. Comparar a linha inteira
  -- protege também colunas que venham a ser acrescentadas.
  if to_jsonb(new) - array['user2_id', 'status'] is distinct from to_jsonb(old) - array['user2_id', 'status'] then
    raise exception 'Couple data cannot be changed' using errcode = 'PT403';
  end if;

  -- user2_id só pode ser preenchido pela própria pessoa convidada.
  if new.user2_id is distinct from old.user2_id
     and (old.user2_id is not null
          or old.status is distinct from 'pending'
          or new.user2_id is distinct from v_uid
          or v_uid = old.user1_id
          or lower(old.user2_email) is distinct from v_email) then
    raise exception 'Only the invited person can join' using errcode = 'PT403';
  end if;

  -- Só a pessoa convidada aceita ou rejeita, e só enquanto está pendente.
  if new.status is distinct from old.status
     and (old.status is distinct from 'pending'
          or new.status is null
          or new.status not in ('active', 'rejected')
          or new.user2_id is distinct from v_uid
          or v_uid = old.user1_id) then
    raise exception 'Only the invited person can answer the invite' using errcode = 'PT403';
  end if;

  return new;
end;
$$;
revoke all on function private.guard_couples from public;

drop trigger if exists guard_couples on public.couples;
create trigger guard_couples
  before insert or update on public.couples
  for each row execute function private.guard_couples();

-- ---------- Políticas restritivas ----------
-- Somam-se (AND) às políticas existentes: só podem apertar o acesso, nunca abrir.
-- A exceção são as duas políticas de convite em couples, que são permissivas.
drop policy if exists couples_participants_only on public.couples;
create policy couples_participants_only on public.couples
  as restrictive for all to anon, authenticated
  using (
    (select auth.uid()) in (user1_id, user2_id)
    or (status = 'pending' and user2_id is null and lower(user2_email) = (select private.current_email()))
  )
  with check (
    (select auth.uid()) in (user1_id, user2_id)
    or (status = 'pending' and user2_id is null and lower(user2_email) = (select private.current_email()))
  );

-- A política couples_members só mostra o casal a user1_id e user2_id. Num convite
-- por aceitar, user2_id é NULL, por isso a pessoa convidada não o via nem o podia
-- aceitar. Estas duas abrem só isso: o convite pendente dirigido ao seu email.
-- O trigger guard_couples continua a limitar o que pode mudar na linha.
drop policy if exists couples_invitee_select on public.couples;
create policy couples_invitee_select on public.couples
  for select to authenticated
  using (
    status = 'pending' and user2_id is null
    and lower(user2_email) = (select private.current_email())
  );

drop policy if exists couples_invitee_answer on public.couples;
create policy couples_invitee_answer on public.couples
  for update to authenticated
  using (
    status = 'pending' and user2_id is null
    and lower(user2_email) = (select private.current_email())
  )
  with check (user2_id = (select auth.uid()));

drop policy if exists couple_expenses_active_members_only on public.couple_expenses;
create policy couple_expenses_active_members_only on public.couple_expenses
  as restrictive for all to anon, authenticated
  using (private.is_active_couple_member(couple_id))
  with check (private.is_active_couple_member(couple_id));

-- A tarefa diária copia estas linhas para as contas pessoais com service role.
drop policy if exists couple_recurring_active_members_only on public.couple_recurring_expenses;
create policy couple_recurring_active_members_only on public.couple_recurring_expenses
  as restrictive for all to anon, authenticated
  using (private.is_active_couple_member(couple_id))
  with check (private.is_active_couple_member(couple_id));

-- O mesmo para as recorrentes pessoais: personal-recurring-auto cria despesas na
-- conta que estiver em user_id, também com service role.
drop policy if exists recurring_expenses_own_only on public.recurring_expenses;
create policy recurring_expenses_own_only on public.recurring_expenses
  as restrictive for all to anon, authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

-- expenses_own também aceita from_couple = true no with check, por isso remover só
-- allow_couple_expense_insert não chegava: as regras abaixo é que fecham as duas.
-- expenses: cada pessoa só lê, cria, altera e apaga as suas.
drop policy if exists allow_couple_expense_insert on public.expenses;

drop policy if exists expenses_own_select on public.expenses;
create policy expenses_own_select on public.expenses
  as restrictive for select to anon, authenticated
  using (user_id = (select auth.uid()));

drop policy if exists expenses_own_insert on public.expenses;
create policy expenses_own_insert on public.expenses
  as restrictive for insert to anon, authenticated
  with check (user_id = (select auth.uid()));

drop policy if exists expenses_own_update on public.expenses;
create policy expenses_own_update on public.expenses
  as restrictive for update to anon, authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

drop policy if exists expenses_own_delete on public.expenses;
create policy expenses_own_delete on public.expenses
  as restrictive for delete to anon, authenticated
  using (user_id = (select auth.uid()));

-- ---------- RPCs novas ----------
-- Recebem só o ID. Contas, valores e descrição vêm da base de dados, nunca do pedido.

-- Tranca a despesa e o casal e confirma que quem chama é membro ativo.
create or replace function private.lock_couple_expense(p_couple_expense_id public.couple_expenses.id%type)
returns public.couples
language plpgsql
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_couple public.couples;
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode = 'PT401';
  end if;

  select c.* into v_couple
  from public.couple_expenses e
  join public.couples c on c.id = e.couple_id
  where e.id = p_couple_expense_id
  for update of e
  for share of c;

  -- Mesma resposta para "não existe" e "não é tua": não revela IDs válidos.
  if not found or not coalesce(v_uid in (v_couple.user1_id, v_couple.user2_id), false) then
    raise exception 'Expense not found' using errcode = 'PT404';
  end if;

  if v_couple.status is distinct from 'active' or v_couple.user2_id is null then
    raise exception 'Couple not active' using errcode = 'PT403';
  end if;

  return v_couple;
end;
$$;
revoke all on function private.lock_couple_expense from public;

-- Põe as cópias pessoais de acordo com a despesa: uma por membro se estiver
-- liquidada, nenhuma se não estiver. Apagar e inserir é uma só transação.
create or replace function public.sync_couple_expense(p_couple_expense_id public.couple_expenses.id%type)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_couple public.couples;
  v_expense public.couple_expenses;
begin
  v_couple := private.lock_couple_expense(p_couple_expense_id);
  select * into strict v_expense from public.couple_expenses where id = p_couple_expense_id;

  delete from public.expenses
  where couple_expense_id = v_expense.id
    and user_id in (v_couple.user1_id, v_couple.user2_id);

  if v_expense.liquidado is not true then
    return false;
  end if;

  insert into public.expenses
    (user_id, descricao, valor, cat, subcat, data, tipo, world, from_couple, couple_expense_id)
  select m.user_id, v_expense.descricao, m.valor, v_expense.cat, '👫 Casal', v_expense.data,
         coalesce(nullif(v_expense.tipo, ''), 'necessidade'), 'pessoal', true, v_expense.id
  from (values (v_couple.user1_id, v_expense.split_user1),
               (v_couple.user2_id, v_expense.split_user2)) as m (user_id, valor);

  return true;
end;
$$;

-- Apaga a despesa conjunta e as duas cópias numa só transação.
create or replace function public.delete_couple_expense(p_couple_expense_id public.couple_expenses.id%type)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_couple public.couples;
begin
  v_couple := private.lock_couple_expense(p_couple_expense_id);

  delete from public.expenses
  where couple_expense_id = p_couple_expense_id
    and user_id in (v_couple.user1_id, v_couple.user2_id);

  delete from public.couple_expenses where id = p_couple_expense_id;
end;
$$;

-- O Supabase dá EXECUTE a anon por omissão, por isso não basta revogar a PUBLIC.
revoke all on function public.sync_couple_expense from public, anon;
revoke all on function public.delete_couple_expense from public, anon;
grant execute on function public.sync_couple_expense to authenticated;
grant execute on function public.delete_couple_expense to authenticated;

-- ---------- Conta conjunta criada com o casal ----------
-- Antes, a app ativava o casal e só depois criava couple_account. Se o segundo
-- pedido falhasse, o casal ficava ativo sem conta. Agora é uma só transação: se a
-- conta não puder ser criada, o convite continua pendente e pode ser aceite de novo.
create or replace function private.create_couple_account()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.couple_account (couple_id, saldo, contribuicao_user1, contribuicao_user2)
  values (new.id, 0, 0, 0)
  on conflict (couple_id) do nothing;
  return null;
end;
$$;
revoke all on function private.create_couple_account() from public;

drop trigger if exists create_couple_account on public.couples;
create trigger create_couple_account
  after insert or update of status on public.couples
  for each row when (new.status = 'active')
  execute function private.create_couple_account();

-- Casais já ativos sem conta. Quem já tem conta não é alterado.
insert into public.couple_account (couple_id, saldo, contribuicao_user1, contribuicao_user2)
select id, 0, 0, 0 from public.couples where status = 'active'
on conflict (couple_id) do nothing;

-- ---------- RPC antiga: fechar já o acesso anónimo ----------
-- A assinatura não está no repositório, por isso procura-se pelo nome.
do $$
declare
  f regprocedure;
  n int := 0;
  v_authenticated boolean;
begin
  for f in
    select p.oid::regprocedure from pg_proc p
    where p.pronamespace = 'public'::regnamespace and p.proname = 'insert_couple_expense'
  loop
    -- Mantém o acesso de quem tem conta só se ainda existir: repetir este ficheiro
    -- depois do passo 2 não pode reabrir a RPC.
    v_authenticated := has_function_privilege('authenticated', f, 'execute');
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to service_role', f);
    if v_authenticated then
      execute format('grant execute on function %s to authenticated', f);
    end if;
    n := n + 1;
  end loop;
  if n = 0 then
    raise exception 'Não encontrei public.insert_couple_expense';
  end if;
end $$;

commit;
