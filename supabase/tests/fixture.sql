-- Esquema de produção enviado pelo João a 2026-12-30: colunas, tipos, valores por
-- omissão, constraints, índices únicos e insert_couple_expense. Corre como postgres.
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;

create table public.couples (
  id bigserial primary key,
  user1_id uuid not null references auth.users (id) on delete cascade,
  user2_id uuid references auth.users (id) on delete cascade,
  user1_email text not null,
  user2_email text,
  status text not null default 'pending' check (status in ('pending', 'active', 'rejected')),
  created_at timestamptz default now());
create table public.couple_expenses (
  id bigserial primary key,
  couple_id bigint not null references public.couples (id) on delete cascade,
  created_by uuid not null references auth.users (id) on delete cascade,
  descricao text not null,
  valor numeric(10,2) not null,
  cat text not null,
  subcat text default '',
  tipo text not null check (tipo in ('necessidade', 'desejo', 'investimento')),
  data date not null,
  split_user1 numeric(10,2) not null,
  split_user2 numeric(10,2) not null,
  pago_por uuid not null references auth.users (id),
  liquidado boolean default false,
  created_at timestamptz default now(),
  sync_personal boolean default false);
create table public.couple_recurring_expenses (
  id bigserial primary key,
  couple_id bigint not null references public.couples (id) on delete cascade,
  descricao text not null,
  valor numeric(10,2) not null,
  cat text not null,
  tipo text not null check (tipo in ('necessidade', 'desejo', 'investimento')),
  frequencia text not null check (frequencia in ('mensal', 'semanal', 'anual')),
  proxima_data date not null,
  ativa boolean default true,
  liquidado_auto boolean default true,
  created_at timestamptz default now(),
  split_user1 numeric default 0,
  split_user2 numeric default 0);
create table public.expenses (
  id bigserial primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  descricao text not null,
  valor numeric(10,2) not null,
  cat text not null,
  subcat text default '',
  data date not null,
  tipo text not null check (tipo in ('necessidade', 'desejo', 'investimento')),
  world text not null check (world in ('pessoal', 'clinica')),
  created_at timestamptz default now(),
  from_couple boolean default false,
  couple_expense_id bigint);
create table public.recurring_expenses (
  id bigserial primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  descricao text not null,
  valor numeric(10,2) not null,
  cat text not null,
  subcat text default '',
  tipo text not null check (tipo in ('necessidade', 'desejo', 'investimento')),
  world text not null check (world in ('pessoal', 'clinica')),
  frequencia text not null check (frequencia in ('mensal', 'semanal', 'anual')),
  dia_do_mes integer check (dia_do_mes >= 1 and dia_do_mes <= 31),
  proxima_data date not null,
  ativa boolean default true,
  created_at timestamptz default now(),
  dias_custom integer);

create table public.couple_account (
  id bigserial primary key,
  couple_id bigint not null unique references public.couples (id) on delete cascade,
  saldo numeric(10,2) default 0,
  contribuicao_user1 numeric(10,2) default 0,
  contribuicao_user2 numeric(10,2) default 0,
  updated_at timestamptz default now(),
  orcamento_mensal numeric default 0);

alter table public.couple_account enable row level security;
create policy couple_account_members on public.couple_account for all to public
  using (couple_id in (select couples.id from public.couples
    where couples.user1_id = auth.uid() or couples.user2_id = auth.uid()));
alter table public.couples enable row level security;
alter table public.couple_expenses enable row level security;
alter table public.couple_recurring_expenses enable row level security;
alter table public.recurring_expenses enable row level security;
alter table public.expenses enable row level security;

CREATE OR REPLACE FUNCTION public.insert_couple_expense(p_user1_id uuid, p_user2_id uuid, p_descricao text, p_valor1 numeric, p_valor2 numeric, p_cat text, p_data date, p_tipo text, p_couple_expense_id bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN
  INSERT INTO expenses (user_id, descricao, valor, cat, subcat, data, tipo, world, from_couple, couple_expense_id)
  VALUES (p_user1_id, p_descricao, p_valor1, p_cat, '👫 Casal', p_data, p_tipo, 'pessoal', true, p_couple_expense_id);
  
  IF p_user2_id IS NOT NULL THEN
    INSERT INTO expenses (user_id, descricao, valor, cat, subcat, data, tipo, world, from_couple, couple_expense_id)
    VALUES (p_user2_id, p_descricao, p_valor2, p_cat, '👫 Casal', p_data, p_tipo, 'pessoal', true, p_couple_expense_id);
  END IF;
END;
$function$;

-- Pessoas: u('a') é o ID, u('a') || '@t' o email.
create function public.u(p text) returns uuid language sql immutable
  as $$ select ('00000000-0000-0000-0000-00000000000' || p)::uuid $$;

-- a e b: casal ativo. c e d: casal rejeitado. e convidou f, 6 e 7 (pendentes) e 5 (rejeitou).
insert into public.couples (id, user1_id, user2_id, user1_email, user2_email, status) values
  (1, u('a'), u('b'), 'a@t', 'b@t', 'active'),
  (2, u('c'), u('d'), 'c@t', 'd@t', 'rejected'),
  (3, u('e'), null, 'e@t', 'f@t', 'pending'),
  (4, u('e'), null, 'e@t', '6@t', 'pending'),
  (5, u('e'), null, 'e@t', '7@t', 'pending'),
  (6, u('e'), null, 'e@t', '5@t', 'rejected');
insert into public.couple_expenses (id, couple_id, created_by, pago_por, descricao, valor, cat, tipo, data, split_user1, split_user2, liquidado) values
  (1, 1, u('a'), u('a'), 'renda', 10, 'casa', 'necessidade', '2026-12-01', 6, 4, true),
  (2, 1, u('b'), u('b'), 'luz', 8, 'casa', 'desejo', '2026-12-02', 4, 4, false),
  (3, 2, u('c'), u('c'), 'antiga', 8, 'casa', 'necessidade', '2026-12-02', 4, 4, true);
insert into public.couple_recurring_expenses (id, couple_id, descricao, valor, cat, tipo, frequencia, proxima_data) values
  (1, 1, 'net', 30, 'casa', 'necessidade', 'mensal', '2027-01-01');
insert into public.recurring_expenses (id, user_id, descricao, valor, cat, tipo, world, frequencia, proxima_data) values
  (1, u('b'), 'ginásio', 20, 'saude', 'desejo', 'pessoal', 'mensal', '2027-01-01');
-- O casal 1 fica de propósito sem conta: é o estado que a migration corrige.
select setval('public.couples_id_seq', 100), setval('public.couple_expenses_id_seq', 100),
  setval('public.couple_recurring_expenses_id_seq', 100), setval('public.recurring_expenses_id_seq', 100);
insert into public.expenses (user_id, descricao, valor, cat, data, tipo, world, from_couple, couple_expense_id) values
  (u('a'), 'renda', 6, 'casa', '2026-12-01', 'necessidade', 'pessoal', true, 1),
  (u('b'), 'renda', 4, 'casa', '2026-12-01', 'necessidade', 'pessoal', true, 1),
  (u('c'), 'antiga', 4, 'casa', '2026-12-02', 'necessidade', 'pessoal', true, 3),
  (u('b'), 'pessoal de b', 99, 'saude', '2026-12-03', 'desejo', 'pessoal', false, null);

-- Comandos de inserção curtos, para os testes. Só devolvem texto.
create function public.i_exp(p_user text, p_valor numeric, p_couple boolean default false) returns text language sql as $$
  select format('insert into expenses (user_id, descricao, valor, cat, data, tipo, world, from_couple) values (%L, ''x'', %s, ''c'', ''2026-12-01'', ''desejo'', ''pessoal'', %L) returning *', u(p_user), p_valor, p_couple) $$;
create function public.i_rec(p_user text) returns text language sql as $$
  select format('insert into recurring_expenses (user_id, descricao, valor, cat, tipo, world, frequencia, proxima_data) values (%L, ''x'', 1, ''c'', ''desejo'', ''pessoal'', ''mensal'', ''2027-01-01'') returning *', u(p_user)) $$;
create function public.i_ce(p_couple int, p_who text) returns text language sql as $$
  select format('insert into couple_expenses (couple_id, created_by, pago_por, descricao, valor, cat, tipo, data, split_user1, split_user2) values (%s, %L, %L, ''x'', 2, ''c'', ''desejo'', ''2026-12-01'', 1, 1) returning *', p_couple, u(p_who), u(p_who)) $$;
create function public.i_crec(p_couple int) returns text language sql as $$
  select format('insert into couple_recurring_expenses (couple_id, descricao, valor, cat, tipo, frequencia, proxima_data) values (%s, ''x'', 1, ''c'', ''desejo'', ''mensal'', ''2027-01-01'') returning *', p_couple) $$;
create function public.i_couple(p1 text, e1 text, p2 text, e2 text, st text) returns text language sql as $$
  select format('insert into couples (user1_id, user1_email, user2_id, user2_email, status) values (%L, %L, %L, %L, %L) returning *', u(p1), e1, u(p2), e2, st) $$;
create function public.old_rpc() returns text language sql as $$
  select format('select insert_couple_expense(%L, null, ''x'', 1, 1, ''c'', ''2026-12-01'', ''desejo'', 1)', u('b')) $$;

-- Tudo o que as migrations podem mudar, para confirmar que uma falha não deixa restos.
create function public.t_catalogo() returns text language sql as $$
  select md5(string_agg(x, '|' order by x)) from (
    select 'p' || (p.*)::text as x from pg_policies p
    union all select 'f' || p.oid::regprocedure || coalesce(p.proacl::text, '') || md5(p.prosrc) from pg_proc p
      where p.pronamespace::regnamespace::text in ('public', 'private')
    union all select 't' || pg_get_triggerdef(oid) from pg_trigger where not tgisinternal
    union all select 'n' || nspname || coalesce(nspacl::text, '') from pg_namespace where nspname !~ '^pg_'
  ) s $$;
create table public.t_estado (nome text primary key, valor text);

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
-- Sessão cujo email não é o de auth.users.
create function public.t_as_email(p_who text, p_email text, p_sql text) returns text language plpgsql as $$
declare n bigint;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', u(p_who), 'email', p_email)::text, true);
  set local role authenticated;
  execute p_sql; get diagnostics n = row_count;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return 'ok:' || n;
end $$;
create function public.t_eq(p_name text, p_got text, p_want text) returns void language plpgsql as $$
begin
  if p_got is distinct from p_want then
    raise exception 'FALHOU %: esperado %, obtido %', p_name, p_want, p_got;
  end if;
  raise notice 'ok  %', p_name;
end $$;
revoke all on public.t_estado from anon, authenticated;
