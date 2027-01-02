-- public.profiles e public.subscriptions passam a ser só de leitura para os papéis
-- da API (anon e authenticated). A app só lê estas tabelas. Quem escreve:
--   * o registo de contas (handle_new_user e create_trial_on_signup);
--   * a service role (stripe-webhook);
--   * a administração, no SQL Editor.
-- As políticas RLS não mudam: cada pessoa continua a ler só as suas linhas.
-- O ficheiro corre numa só transação: se alguma verificação falhar, nada muda.

begin;

-- Se outra operação estiver a usar as tabelas, desiste em vez de bloquear a app.
set local lock_timeout = '5s';

-- Retirar a permissão na tabela retira também a que exista em colunas soltas.
revoke all on table public.profiles, public.subscriptions from public, anon, authenticated;
grant select on table public.profiles, public.subscriptions to anon, authenticated;

do $$
declare
  papel text;
  tabela text;
begin
  foreach tabela in array array['public.profiles', 'public.subscriptions'] loop
    if not (select relrowsecurity from pg_class where oid = tabela::regclass) then
      raise exception 'RLS desligado em %: rever antes de continuar', tabela;
    end if;
    foreach papel in array array['anon', 'authenticated'] loop
      -- Apanha permissões herdadas de outro papel ou dadas por outro utilizador.
      if has_table_privilege(papel, tabela, 'insert, update, delete, truncate')
         or has_any_column_privilege(papel, tabela, 'insert, update') then
        raise exception 'O papel % ainda consegue escrever em %', papel, tabela;
      end if;
    end loop;
    -- Com vários privilégios numa só chamada, bastaria ter um deles.
    if not (has_table_privilege('service_role', tabela, 'insert')
            and has_table_privilege('service_role', tabela, 'update')) then
      raise exception 'service_role não consegue escrever em %', tabela;
    end if;
  end loop;

  -- O registo de contas depende de estas funções correrem com as permissões do dono.
  if (select count(*) from pg_proc
      where (oid = to_regprocedure('public.handle_new_user()')
             and prosecdef and has_table_privilege(proowner, 'public.profiles', 'insert'))
         or (oid = to_regprocedure('public.create_trial_on_signup()')
             and prosecdef and has_table_privilege(proowner, 'public.subscriptions', 'insert'))) <> 2 then
    raise exception 'As funções de registo não conseguiriam criar o perfil e a subscrição';
  end if;
end $$;

commit;
