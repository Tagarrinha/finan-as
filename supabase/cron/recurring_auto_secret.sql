-- Põe os dois comandos do pg_cron a enviar também o segredo x-cron-secret.
-- Antes: criar no Vault o segredo cron_authorization com a chave anon do projeto
-- (Settings > API Keys, sem "Bearer"). Substitui a chave service_role que está hoje
-- escrita nos comandos. Mantém horários, nomes e URL. Não mostra nenhum valor.
-- As funções publicadas hoje ignoram o cabeçalho novo, por isso pode ser aplicado
-- antes do deploy. Ou muda os dois comandos, ou nenhum. Pode ser repetido.
--
-- Não está em migrations/ porque depende do que existe em cada projeto.
do $$
declare
  v_jobs int;
  v_payload text;
  j record;
  v_url text;
begin
  select count(*) into v_jobs from cron.job where command ~ '(couple|personal)-recurring-auto';
  if v_jobs <> 2 then
    raise exception 'Esperava 2 tarefas no pg_cron, encontrei %', v_jobs;
  end if;

  -- A chave só serve para passar o verify_jwt, por isso basta a anon, que é pública.
  -- A service_role dá acesso total aos dados e não deve andar em pedidos HTTP.
  select split_part(decrypted_secret, '.', 2) into v_payload
  from vault.decrypted_secrets where name = 'cron_authorization';
  if v_payload is null then
    raise exception 'Cria primeiro no Vault o segredo cron_authorization, com a chave anon do projeto';
  end if;
  v_payload := rpad(translate(v_payload, '-_', '+/'), (ceil(length(v_payload) / 4.0) * 4)::int, '=');
  if convert_from(decode(v_payload, 'base64'), 'utf8')::jsonb ->> 'role' is distinct from 'anon' then
    raise exception 'O segredo cron_authorization não tem a chave anon';
  end if;

  if not exists (select 1 from vault.decrypted_secrets where name = 'cron_secret') then
    perform vault.create_secret(
      replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''),
      'cron_secret', 'Igual ao segredo CRON_SECRET das Edge Functions');
  end if;

  for j in select jobid, command from cron.job where command ~ '(couple|personal)-recurring-auto' loop
    v_url := substring(j.command from 'https://[A-Za-z0-9.-]+/functions/v1/(?:couple|personal)-recurring-auto');
    if v_url is null then
      raise exception 'Não encontrei o URL da função na tarefa %: adaptar à mão', j.jobid;
    end if;
    perform cron.alter_job(j.jobid, command := format($cmd$
select net.http_post(
  url := %L,
  headers := jsonb_build_object(
    'Content-Type', 'application/json',
    'Authorization', 'Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name = 'cron_authorization'),
    'x-cron-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'cron_secret')),
  body := '{}'::jsonb,
  timeout_milliseconds := 60000);
$cmd$, v_url));
  end loop;
end $$;

-- Confirmação, sem valores: as duas linhas têm de dar true nas duas colunas.
select jobname, schedule, active,
       command like '%x-cron-secret%' as envia_segredo,
       command !~ 'eyJ|sb_' as sem_chave_no_texto
from cron.job where command ~ '(couple|personal)-recurring-auto' order by jobname;
