-- As seis políticas de produção, copiadas do resultado de pg_policies enviado pelo
-- João a 2026-12-30. O fim do ficheiro confirma que ficaram iguais.
create policy couple_expenses_members on public.couple_expenses as permissive for all to public
  using (couple_id in (select couples.id from public.couples
    where couples.user1_id = auth.uid() or couples.user2_id = auth.uid()));
create policy couple_recurring_members on public.couple_recurring_expenses as permissive for all to public
  using (couple_id in (select couples.id from public.couples
    where couples.user1_id = auth.uid() or couples.user2_id = auth.uid()));
create policy couples_members on public.couples as permissive for all to public
  using (auth.uid() = user1_id or auth.uid() = user2_id);
create policy allow_couple_expense_insert on public.expenses as permissive for insert to authenticated
  with check (auth.uid() = user_id or from_couple = true);
create policy expenses_own on public.expenses as permissive for all to public
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id or from_couple = true);
create policy recurring_own on public.recurring_expenses as permissive for all to public
  using (auth.uid() = user_id);

-- Compara com o texto enviado, ignorando só espaços e parênteses.
create temp table esperado (tablename text, policyname text, permissive text, roles text, cmd text, qual text, with_check text);
insert into esperado values
  ('couple_expenses', 'couple_expenses_members', 'PERMISSIVE', '{public}', 'ALL', '(couple_id IN (SELECT couples.id FROM couples WHERE couples.user1_id = auth.uid() OR couples.user2_id = auth.uid()))', null),
  ('couple_recurring_expenses', 'couple_recurring_members', 'PERMISSIVE', '{public}', 'ALL', '(couple_id IN (SELECT couples.id FROM couples WHERE couples.user1_id = auth.uid() OR couples.user2_id = auth.uid()))', null),
  ('couples', 'couples_members', 'PERMISSIVE', '{public}', 'ALL', '((auth.uid() = user1_id) OR (auth.uid() = user2_id))', null),
  ('expenses', 'allow_couple_expense_insert', 'PERMISSIVE', '{authenticated}', 'INSERT', null, '((auth.uid() = user_id) OR (from_couple = true))'),
  ('expenses', 'expenses_own', 'PERMISSIVE', '{public}', 'ALL', '(auth.uid() = user_id)', '((auth.uid() = user_id) OR (from_couple = true))'),
  ('recurring_expenses', 'recurring_own', 'PERMISSIVE', '{public}', 'ALL', '(auth.uid() = user_id)', null);
with real as (
  select tablename::text, policyname::text, permissive, roles::text, cmd,
         regexp_replace(qual, '[\s()]', '', 'g') as qual, regexp_replace(with_check, '[\s()]', '', 'g') as with_check
  from pg_policies where schemaname = 'public' and tablename <> 'couple_account'
), pedido as (
  select tablename, policyname, permissive, roles, cmd,
         regexp_replace(qual, '[\s()]', '', 'g') as qual, regexp_replace(with_check, '[\s()]', '', 'g') as with_check
  from esperado
)
select t_eq('políticas iguais às de produção', (select count(*) from (select * from real intersect select * from pedido) i) || ' iguais, '
  || (select count(*) from ((select * from real except select * from pedido) union all (select * from pedido except select * from real)) d) || ' diferentes',
  '6 iguais, 0 diferentes');
