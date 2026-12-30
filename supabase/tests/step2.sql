-- Depois do passo 2.
begin;
select t_eq('com conta: RPC antiga fechada', t_as('a', $q$select insert_couple_expense('00000000-0000-0000-0000-00000000000b', null, 'x', 1, 1, 'c', '2026-12-01', 't', 1)$q$), '42501');
select t_eq('service role: RPC antiga funciona', t_as('service', $q$select insert_couple_expense('00000000-0000-0000-0000-00000000000a', null, 'x', 1, 1, 'c', '2026-12-01', 't', 1)$q$), 'ok:1');
select t_eq('estranho: apagar expenses alheias', t_as('9', 'delete from expenses'), 'ok:0');
select t_eq('parceiro: apagar expenses do outro', t_as('a', $q$delete from expenses where user_id = '00000000-0000-0000-0000-00000000000b'$q$), 'ok:0');
select t_eq('despesa pessoal: apagar', t_as('b', 'delete from expenses where valor = 99'), 'ok:1');
select t_eq('membro: delete_couple_expense apaga as duas cópias', t_as('a', 'select delete_couple_expense(1)'), 'ok:1');
select t_eq('sem despesa nem cópias', (select count(*)::text from couple_expenses where id = 1), '0');
rollback;
