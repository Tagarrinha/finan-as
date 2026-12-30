-- Segurança do modo casal, passo 2 de 2.
-- Aplicar só depois de a nova versão da app estar publicada. Até lá, qualquer
-- utilizador com conta ainda pode chamar insert_couple_expense.

begin;

set local lock_timeout = '5s';

do $$
declare
  f regprocedure;
  n int := 0;
begin
  if to_regprocedure('private.guard_couples()') is null then
    raise exception 'Falta aplicar o passo 1 (couple_security_guards)';
  end if;

  -- Só a tarefa diária couple-recurring-auto (service role) continua a usá-la.
  for f in
    select p.oid::regprocedure from pg_proc p
    where p.pronamespace = 'public'::regnamespace and p.proname = 'insert_couple_expense'
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
    n := n + 1;
  end loop;
  if n = 0 then
    raise exception 'Não encontrei public.insert_couple_expense';
  end if;
end $$;

drop policy if exists expenses_own_delete on public.expenses;
create policy expenses_own_delete on public.expenses
  as restrictive for delete to anon, authenticated
  using (user_id = (select auth.uid()));

commit;
