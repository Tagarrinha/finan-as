-- Desfaz o passo 1 (desfazer primeiro o passo 2). A app nova deixa de conseguir
-- sincronizar e apagar despesas do casal: repor antes a versão anterior.
-- ATENÇÃO: reabre falhas. expenses_own aceita from_couple = true, por isso qualquer
-- utilizador volta a poder inserir despesas na conta de outro, e a criar casais
-- falsos. Os convites deixam outra vez de ser visíveis para a pessoa convidada.
-- De propósito, não repõe allow_couple_expense_insert nem o acesso anónimo a
-- insert_couple_expense: a app não precisa de nenhum dos dois. O schema private
-- fica, vazio. As contas conjuntas já criadas ficam.
begin;
drop function if exists public.sync_couple_expense;
drop function if exists public.delete_couple_expense;
drop function if exists private.lock_couple_expense;
drop policy if exists expenses_own_select on public.expenses;
drop policy if exists expenses_own_insert on public.expenses;
drop policy if exists expenses_own_update on public.expenses;
drop policy if exists expenses_own_delete on public.expenses;
drop policy if exists recurring_expenses_own_only on public.recurring_expenses;
drop policy if exists couple_recurring_active_members_only on public.couple_recurring_expenses;
drop policy if exists couple_expenses_active_members_only on public.couple_expenses;
drop policy if exists couples_invitee_select on public.couples;
drop policy if exists couples_invitee_answer on public.couples;
drop policy if exists couples_participants_only on public.couples;
drop trigger if exists create_couple_account on public.couples;
drop function if exists private.create_couple_account;
drop trigger if exists guard_couples on public.couples;
drop function if exists private.guard_couples;
drop function if exists private.current_email;
drop function if exists private.is_active_couple_member;
commit;
