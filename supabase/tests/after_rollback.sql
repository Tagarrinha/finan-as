-- Depois de desfazer os dois passos.
begin;
select t_eq('rollback: funções e trigger removidos', (select count(*)::text from pg_proc
  where proname in ('sync_couple_expense', 'delete_couple_expense', 'lock_couple_expense', 'guard_couples', 'current_email', 'is_active_couple_member', 'create_couple_account')), '0');
select t_eq('rollback: só faltam as políticas removidas de propósito', (select string_agg(policyname, ',' order by policyname) from pg_policies where tablename <> 'couple_account'),
  (select string_agg(n, ',' order by n) from unnest(string_to_array(:'politicas_finais', ',')) n));
select t_eq('rollback: RPC antiga responde à app antiga', t_as('a', old_rpc()), 'ok:1');
select t_eq('rollback: RPC antiga continua fechada a anónimos', t_as('anon', old_rpc()), '42501');
select t_eq('rollback: AVISO, reabre a inserção em conta alheia', t_as('9', replace(i_exp('b', 1, true), ' returning *', '')), 'ok:1');
rollback;
