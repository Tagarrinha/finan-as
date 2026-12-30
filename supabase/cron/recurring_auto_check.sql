-- Só leitura. Não mostra chaves nem dados de utilizadores. Correr no SQL Editor do
-- Supabase, uma consulta de cada vez, antes de aplicar o resto.

-- 1. Como o pg_cron chama as duas tarefas, com qualquer chave tapada, e que papel tem
--    a chave enviada em Authorization (anon ou service_role).
with jobs as (
  select jobid, jobname, schedule, active, username, command,
         split_part(substring(command from 'eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+'), '.', 2) as payload
  from cron.job
  where command ~ '(couple|personal)-recurring-auto'
)
select jobid, jobname, schedule, active, username,
       case when payload <> '' then convert_from(decode(rpad(translate(payload, '-_', '+/'),
         (ceil(length(payload) / 4.0) * 4)::int, '='), 'base64'), 'utf8')::jsonb ->> 'role' end as papel_da_chave,
       regexp_replace(command, '(eyJ|sb_)[A-Za-z0-9._-]+', '<CHAVE>', 'g') as comando
from jobs order by jobname;

-- 2. As tarefas estão a funcionar? Recorrentes ativas que já deviam ter sido tratadas.
--    "anuais" conta as pessoais anuais vencidas: a versão atual repete-as todos os dias.
select (select count(*) from public.recurring_expenses
        where ativa and proxima_data::date < current_date) as pessoais_em_atraso,
       (select count(*) from public.recurring_expenses
        where ativa and proxima_data::date <= current_date and frequencia = 'anual') as anuais,
       (select count(*) from public.couple_recurring_expenses r join public.couples c on c.id = r.couple_id
        where r.ativa and r.proxima_data::date < current_date and c.status = 'active') as casal_em_atraso,
       (select count(*) from public.couple_recurring_expenses r join public.couples c on c.id = r.couple_id
        where r.ativa and c.status is distinct from 'active') as de_casais_inativos;

-- 3. O que a função SQL antiga grava nas contas pessoais. A tarefa nova grava o mesmo
--    que couple-expense-sync: confirmar que insert_couple_expense não faz mais nada.
select pg_get_functiondef(p.oid) from pg_proc p
where p.pronamespace = 'public'::regnamespace and p.proname = 'insert_couple_expense';
