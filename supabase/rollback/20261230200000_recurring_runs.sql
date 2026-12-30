-- Desfaz 20261230200000_recurring_runs.sql. Publicar primeiro a versão anterior das
-- duas Edge Functions: a nova falha sem estas funções SQL (sem criar despesas).
begin;
set local lock_timeout = '5s';
drop function if exists public.process_recurring_expense(bigint, date, date, date);
drop function if exists public.process_couple_recurring_expense(bigint, date, date, date, text);
alter table public.recurring_expenses drop column if exists ultima_execucao;
alter table public.couple_recurring_expenses drop column if exists ultima_execucao;
commit;
