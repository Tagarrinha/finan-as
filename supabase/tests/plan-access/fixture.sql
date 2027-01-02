-- Imitação local do Supabase, só para testes. Corre como superutilizador e passa a
-- "postgres", que no Supabase NÃO é superutilizador.
create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;
create role supabase_auth_admin login;
create role postgres login createrole createdb bypassrls;
grant anon, authenticated, service_role to postgres;
grant all on schema public to postgres;
grant usage on schema public to anon, authenticated, service_role;
create schema auth authorization supabase_auth_admin;
grant usage on schema auth to anon, authenticated, service_role, postgres;
create function auth.uid() returns uuid language sql stable
  as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
create table auth.users (id uuid primary key, email text, raw_user_meta_data jsonb default '{}');
alter table auth.users owner to supabase_auth_admin;
grant select, references, trigger on auth.users to postgres;

set role postgres;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
create table public.profiles (id uuid primary key references auth.users on delete cascade, name text not null, created_at timestamptz default now(), is_beta boolean default false);
create table public.subscriptions (id uuid primary key default gen_random_uuid(), user_id uuid unique references auth.users on delete cascade, stripe_customer_id text, stripe_subscription_id text, plan text default 'free', status text default 'active', created_at timestamptz default now(), updated_at timestamptz default now(), trial_ends_at timestamptz);
create table public.user_settings (user_id uuid primary key references auth.users on delete cascade);
alter table public.profiles enable row level security;
alter table public.subscriptions enable row level security;
alter table public.user_settings enable row level security;
create policy profiles_own on public.profiles for all using (auth.uid() = id);
create policy "Users can view own subscription" on public.subscriptions for select using (auth.uid() = user_id);

create function public.create_trial_on_signup() returns trigger language plpgsql security definer as $$
begin
  insert into public.subscriptions (user_id, plan, status, trial_ends_at)
  values (new.id, 'free', 'trial', now() + interval '14 days')
  on conflict (user_id) do nothing;
  return new;
end $$;
create function public.handle_new_user() returns trigger language plpgsql security definer as $$
begin
  insert into public.profiles (id, name)
  values (new.id, coalesce(new.raw_user_meta_data->>'name', split_part(new.email, '@', 1)));
  insert into public.user_settings (user_id) values (new.id) on conflict do nothing;
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users for each row execute function public.handle_new_user();
create trigger on_auth_user_created_trial after insert on auth.users for each row execute function public.create_trial_on_signup();

-- Corre um comando como a API o faria, desfaz os efeitos e devolve 'ok:<linhas>' ou o erro.
create function public.t_as(p_role text, p_user uuid, p_sql text) returns text language plpgsql as $$
declare n bigint; r text;
begin
  perform set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true);
  execute format('set local role %I', p_role);
  begin
    execute p_sql; get diagnostics n = row_count;
    raise exception using errcode = 'ZZ999', message = 'ok:' || n;
  exception when sqlstate 'ZZ999' then r := sqlerrm;
    when others then r := sqlstate;
  end;
  set local role postgres;
  return r;
end $$;
create function public.t_eq(p_name text, p_got text, p_want text) returns void language plpgsql as $$
begin
  if p_got is distinct from p_want then
    raise exception 'FALHOU %: esperado %, obtido %', p_name, p_want, p_got;
  end if;
  raise notice 'ok  %', p_name;
end $$;
create function public.u(p text) returns uuid language sql immutable
  as $$ select ('00000000-0000-0000-0000-00000000000' || p)::uuid $$;
reset role;

-- a: conta normal. b: acesso beta dado pela administração. c: subscrição paga.
insert into auth.users (id, email) values (public.u('a'), 'a@t'), (public.u('b'), 'b@t'), (public.u('c'), 'c@t');
update public.profiles set is_beta = true where id = public.u('b');
update public.subscriptions set plan = 'premium', status = 'active' where user_id = public.u('c');
