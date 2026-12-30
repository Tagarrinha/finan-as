-- Desfaz o passo 2. Volta a deixar qualquer utilizador com conta chamar
-- insert_couple_expense: usar só se a app publicada ainda precisar dela.
begin;
do $$
declare
  f regprocedure;
begin
  for f in
    select p.oid::regprocedure from pg_proc p
    where p.pronamespace = 'public'::regnamespace and p.proname = 'insert_couple_expense'
  loop
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;
drop policy if exists expenses_own_delete on public.expenses;
commit;
