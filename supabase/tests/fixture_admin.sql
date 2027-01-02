-- Imitação local do Supabase, só para testes. Corre como superutilizador.
-- Como no Supabase, as migrations correm depois como "postgres", que NÃO é
-- superutilizador, e auth.users pertence a outro papel e tem RLS.
create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;
create role supabase_auth_admin nologin;
create role postgres login createrole createdb bypassrls;
grant anon, authenticated, service_role to postgres;
grant all on schema public to postgres;
grant create on database postgres to postgres;
grant usage on schema public to anon, authenticated, service_role;
create schema auth authorization supabase_auth_admin;
grant usage on schema auth to anon, authenticated, service_role, postgres;
create function auth.jwt() returns jsonb language sql stable
  as $$ select nullif(current_setting('request.jwt.claims', true), '')::jsonb $$;
create function auth.uid() returns uuid language sql stable
  as $$ select (auth.jwt() ->> 'sub')::uuid $$;
create table auth.users (id uuid primary key, email text, email_confirmed_at timestamptz);
alter table auth.users owner to supabase_auth_admin;
alter table auth.users enable row level security;
grant select, references on auth.users to postgres;
insert into auth.users
  select ('00000000-0000-0000-0000-00000000000' || u)::uuid, u || '@t', now()
  from unnest(string_to_array('0123456789abcdef', null)) u;
-- 6 nunca confirmou o email. 7 mudou de email, mas a sessão ainda traz o antigo.
update auth.users set email_confirmed_at = null where email = '6@t';
update auth.users set email = 'novo7@t' where email = '7@t';
