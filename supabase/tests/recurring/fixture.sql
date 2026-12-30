-- Imitação local do Supabase, só para testes. O esquema real não está no
-- repositório: tabelas deduzidas do código.
create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;

create table public.couples (id bigserial primary key, user1_id uuid, user2_id uuid, status text);
create table public.couple_expenses (id bigserial primary key,
  couple_id bigint references public.couples on delete cascade, created_by uuid, descricao text,
  valor numeric, cat text, subcat text, tipo text, data date, split_user1 numeric,
  split_user2 numeric, pago_por uuid, liquidado boolean default false);
create table public.couple_recurring_expenses (id bigserial primary key,
  couple_id bigint references public.couples on delete cascade, descricao text, valor numeric,
  cat text, tipo text, frequencia text, proxima_data date, ativa boolean default true,
  liquidado_auto boolean, split_user1 numeric, split_user2 numeric);
create table public.recurring_expenses (id bigserial primary key, user_id uuid, descricao text,
  valor numeric, cat text, subcat text, tipo text, world text, frequencia text, dias_custom int,
  dia_do_mes int, proxima_data date, ativa boolean default true);
create table public.expenses (id bigserial primary key, user_id uuid not null, descricao text,
  valor numeric, cat text, subcat text, data date, tipo text, world text,
  from_couple boolean default false, couple_expense_id bigint);
-- couple_id é integer na base de dados real, embora couples.id seja bigint.
create table public.notifications (id bigserial primary key, user_id uuid, couple_id integer,
  tipo text, mensagem text, lida boolean);
-- Usada só pela versão antiga da tarefa.
create function public.insert_couple_expense(p_user1_id uuid, p_user2_id uuid, p_descricao text,
  p_valor1 numeric, p_valor2 numeric, p_cat text, p_data date, p_tipo text, p_couple_expense_id bigint)
returns void language sql security definer as $$
  insert into public.expenses (user_id, descricao, valor, cat, subcat, data, tipo, world, from_couple, couple_expense_id)
  select u, p_descricao, v, p_cat, '👫 Casal', p_data, p_tipo, 'pessoal', true, p_couple_expense_id
  from (values (p_user1_id, p_valor1), (p_user2_id, p_valor2)) as m (u, v) where u is not null;
$$;

alter table public.couples enable row level security;
alter table public.couple_expenses enable row level security;
alter table public.couple_recurring_expenses enable row level security;
alter table public.recurring_expenses enable row level security;
alter table public.expenses enable row level security;
alter table public.notifications enable row level security;

insert into public.couples (id, user1_id, user2_id, status) values
  (1, '00000000-0000-0000-0000-00000000000a', '00000000-0000-0000-0000-00000000000b', 'active'),
  (2, '00000000-0000-0000-0000-00000000000c', '00000000-0000-0000-0000-00000000000d', 'rejected');
insert into public.recurring_expenses (id, user_id, descricao, valor, cat, tipo, world, frequencia, proxima_data) values
  (1, '00000000-0000-0000-0000-00000000000a', 'ginásio', 30, 'saude', 'desejo', 'pessoal', 'mensal', '2026-12-30'),
  (2, '00000000-0000-0000-0000-00000000000a', 'seguro', 200, 'casa', 'necessidade', 'pessoal', 'mensal', '2026-10-30'),
  (3, '00000000-0000-0000-0000-00000000000a', 'concorrente', 5, 'casa', 'necessidade', 'pessoal', 'mensal', '2026-12-30');
insert into public.couple_recurring_expenses (id, couple_id, descricao, valor, cat, tipo, frequencia, proxima_data, liquidado_auto, split_user1, split_user2) values
  (1, 1, 'renda', 10.01, 'casa', null, 'mensal', '2026-12-30', true, null, null),
  (2, 1, 'luz', 10, 'casa', 'desejo', 'mensal', '2026-12-30', false, 6, 4),
  (3, 2, 'antiga', 10, 'casa', null, 'mensal', '2026-12-30', true, 5, 5),
  (4, 1, 'concorrente', 8, 'casa', null, 'mensal', '2026-12-30', true, 4, 4);

create function public.t_eq(p_name text, p_got text, p_want text) returns void language plpgsql as $$
begin
  if p_got is distinct from p_want then
    raise exception 'FALHOU %: esperado %, obtido %', p_name, p_want, p_got;
  end if;
  raise notice 'ok  %', p_name;
end $$;
-- Corre uma função como um papel da API; devolve o resultado ou o código do erro.
create function public.t_as(p_role text, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute format('set local role %I', p_role);
  begin
    execute p_sql into r;
  exception when others then r := sqlstate;
  end;
  reset role;
  return r;
end $$;
