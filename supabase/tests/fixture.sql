-- Imitação local do Supabase, só para testes. O esquema real não está no
-- repositório: as tabelas foram deduzidas do código. As políticas estão à parte,
-- em policies_production.sql e policies_worst.sql.
create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;
create schema auth;
grant usage on schema auth to anon, authenticated, service_role;
create function auth.jwt() returns jsonb language sql stable
  as $$ select nullif(current_setting('request.jwt.claims', true), '')::jsonb $$;
create function auth.uid() returns uuid language sql stable
  as $$ select (auth.jwt() ->> 'sub')::uuid $$;
create table auth.users (id uuid primary key, email text, email_confirmed_at timestamptz);
insert into auth.users
  select ('00000000-0000-0000-0000-00000000000' || u)::uuid, u || '@t', now()
  from unnest(string_to_array('0123456789abcdef', null)) u;
-- 6 nunca confirmou o email. 7 mudou de email, mas a sessão ainda traz o antigo.
update auth.users set email_confirmed_at = null where email = '6@t';
update auth.users set email = 'novo7@t' where email = '7@t';
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;

create table public.couples (id bigserial primary key, user1_id uuid, user2_id uuid,
  user1_email text, user2_email text, status text, created_at timestamptz default now());
create table public.couple_expenses (id bigserial primary key,
  couple_id bigint references public.couples on delete cascade, created_by uuid, descricao text,
  valor numeric, cat text, subcat text, tipo text, data date, split_user1 numeric,
  split_user2 numeric, pago_por uuid, liquidado boolean default false);
create table public.couple_recurring_expenses (id bigserial primary key,
  couple_id bigint references public.couples on delete cascade, descricao text, liquidado_auto boolean);
create table public.recurring_expenses (id bigserial primary key, user_id uuid, valor numeric);
create table public.expenses (id bigserial primary key, user_id uuid not null, descricao text,
  valor numeric, cat text, subcat text, data date, tipo text, world text,
  from_couple boolean default false, couple_expense_id bigint);

alter table public.couples enable row level security;
alter table public.couple_expenses enable row level security;
alter table public.couple_recurring_expenses enable row level security;
alter table public.recurring_expenses enable row level security;
alter table public.expenses enable row level security;

create function public.insert_couple_expense(p_user1_id uuid, p_user2_id uuid, p_descricao text,
  p_valor1 numeric, p_valor2 numeric, p_cat text, p_data date, p_tipo text, p_couple_expense_id bigint)
returns void language sql security definer as $$
  insert into public.expenses (user_id, descricao, valor, cat, data, tipo, world, from_couple, couple_expense_id)
  select u, p_descricao, v, p_cat, p_data, p_tipo, 'pessoal', true, p_couple_expense_id
  from (values (p_user1_id, p_valor1), (p_user2_id, p_valor2)) as m (u, v) where u is not null;
$$;

-- a e b: casal ativo. x: atacante. v: vítima convidada por x, ainda sem aceitar.
insert into public.couples (id, user1_id, user2_id, user1_email, user2_email, status) values
  (1, '00000000-0000-0000-0000-00000000000a', '00000000-0000-0000-0000-00000000000b', 'a@t', 'b@t', 'active'),
  (2, '00000000-0000-0000-0000-00000000000c', '00000000-0000-0000-0000-00000000000d', 'c@t', 'd@t', 'rejected'),
  (3, '00000000-0000-0000-0000-00000000000e', null, 'e@t', 'f@t', 'pending'),
  (4, '00000000-0000-0000-0000-00000000000e', null, 'e@t', '6@t', 'pending'),
  (5, '00000000-0000-0000-0000-00000000000e', null, 'e@t', '7@t', 'pending'),
  (6, '00000000-0000-0000-0000-00000000000e', null, 'e@t', '5@t', 'rejected');
insert into public.couple_expenses (id, couple_id, descricao, valor, cat, tipo, data, split_user1, split_user2, liquidado) values
  (1, 1, 'renda', 10, 'casa', null, '2026-12-01', 6, 4, true),
  (2, 1, 'luz', 8, 'casa', 'desejo', '2026-12-02', 4, 4, false),
  (3, 2, 'antiga', 8, 'casa', null, '2026-12-02', 4, 4, true);
select setval('public.couples_id_seq', 100), setval('public.couple_expenses_id_seq', 100);
insert into public.expenses (user_id, descricao, valor, from_couple, couple_expense_id) values
  ('00000000-0000-0000-0000-00000000000a', 'renda', 6, true, 1),
  ('00000000-0000-0000-0000-00000000000b', 'renda', 4, true, 1),
  ('00000000-0000-0000-0000-00000000000c', 'antiga', 4, true, 3),
  ('00000000-0000-0000-0000-00000000000b', 'pessoal de b', 99, false, null);

-- Corre um comando como a API o faria e devolve 'ok:<linhas>' ou o código do erro.
-- Os efeitos ficam; cada teste desfaz com savepoint quando precisa.
create function public.t_as(p_who text, p_sql text) returns text language plpgsql as $$
declare n bigint; r text;
begin
  if p_who = 'anon' then
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    set local role anon;
  elsif p_who = 'service' then
    perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
    set local role service_role;
  else
    perform set_config('request.jwt.claims', json_build_object('role', 'authenticated',
      'sub', '00000000-0000-0000-0000-00000000000' || p_who, 'email', p_who || '@t')::text, true);
    set local role authenticated;
  end if;
  begin
    execute p_sql; get diagnostics n = row_count; r := 'ok:' || n;
  exception when others then r := sqlstate;
  end;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return r;
end $$;
create function public.t_eq(p_name text, p_got text, p_want text) returns void language plpgsql as $$
begin
  if p_got is distinct from p_want then
    raise exception 'FALHOU %: esperado %, obtido %', p_name, p_want, p_got;
  end if;
  raise notice 'ok  %', p_name;
end $$;
revoke all on function public.t_as, public.t_eq from public, anon, authenticated;
