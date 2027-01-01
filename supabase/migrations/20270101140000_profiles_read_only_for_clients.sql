-- public.profiles passa a ser só de leitura para os papéis da API (anon e authenticated).
-- A app só lê esta tabela. Os perfis são criados por handle_new_user, no registo, e
-- continuam a poder ser geridos no SQL Editor e pela service role.
-- A política profiles_own não muda: cada pessoa continua a ler só o seu perfil.
-- O ficheiro corre numa só transação: se alguma verificação falhar, nada muda.

begin;

-- Se outra operação estiver a usar a tabela, desiste em vez de bloquear a app.
set local lock_timeout = '5s';

-- Retirar a permissão na tabela retira também a que exista em colunas soltas.
revoke insert, update, delete, truncate, references, trigger
  on table public.profiles from public, anon, authenticated;

do $$
declare
  papel text;
begin
  if not (select relrowsecurity from pg_class where oid = 'public.profiles'::regclass) then
    raise exception 'RLS desligado em public.profiles: rever antes de continuar';
  end if;

  foreach papel in array array['anon', 'authenticated'] loop
    -- Apanha permissões herdadas de outro papel ou dadas por outro dono.
    if has_table_privilege(papel, 'public.profiles', 'insert, update, delete, truncate')
       or has_any_column_privilege(papel, 'public.profiles', 'insert, update') then
      raise exception 'O papel % ainda consegue escrever em public.profiles', papel;
    end if;
  end loop;

  if not has_table_privilege('authenticated', 'public.profiles', 'select') then
    raise exception 'authenticated deixou de conseguir ler public.profiles';
  end if;

  -- O registo de contas novas depende desta função correr com as permissões do dono.
  if not exists (
    select 1 from pg_proc
    where oid = to_regprocedure('public.handle_new_user()')
      and prosecdef
      and has_table_privilege(proowner, 'public.profiles', 'insert')
  ) then
    raise exception 'handle_new_user não conseguiria criar perfis';
  end if;
end $$;

commit;
