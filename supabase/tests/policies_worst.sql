-- Pior caso: políticas que deixam tudo. As migrations têm de proteger mesmo assim.
create policy regra_base on public.couples for all using (true) with check (true);
create policy regra_base on public.couple_expenses for all using (true) with check (true);
create policy regra_base on public.couple_recurring_expenses for all using (true) with check (true);
create policy regra_base on public.recurring_expenses for all using (true) with check (true);
create policy regra_base on public.expenses for all using (true) with check (true);
create policy allow_couple_expense_insert on public.expenses for insert with check (from_couple = true);
