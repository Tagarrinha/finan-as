-- Depois do passo 1.
begin;
-- Anónimo
select t_eq('anónimo: RPC antiga', t_as('anon', $q$select insert_couple_expense('00000000-0000-0000-0000-00000000000b', null, 'x', 1, 1, 'c', '2026-12-01', 't', 1)$q$), '42501');
select t_eq('anónimo: sync_couple_expense', t_as('anon', 'select sync_couple_expense(1)'), '42501');
select t_eq('anónimo: delete_couple_expense', t_as('anon', 'select delete_couple_expense(1)'), '42501');
select t_eq('anónimo: ler expenses', t_as('anon', 'select * from expenses'), 'ok:0');
select t_eq('anónimo: ler couple_expenses', t_as('anon', 'select * from couple_expenses'), 'ok:0');
select t_eq('anónimo: inserir em expenses', t_as('anon', $q$insert into expenses (user_id, from_couple) values ('00000000-0000-0000-0000-00000000000b', true)$q$), '42501');
select t_eq('anónimo: criar casal', t_as('anon', $q$insert into couples (user1_email, user2_email, status) values ('x', 'b@t', 'pending')$q$), 'PT401');

-- Estranho com conta
select t_eq('estranho: sync', t_as('9', 'select sync_couple_expense(1)'), 'PT404');
select t_eq('estranho: sync de ID inexistente, mesma resposta', t_as('9', 'select sync_couple_expense(999)'), 'PT404');
select t_eq('estranho: delete', t_as('9', 'select delete_couple_expense(1)'), 'PT404');
select t_eq('estranho: inserir em conta alheia', t_as('9', $q$insert into expenses (user_id, from_couple) values ('00000000-0000-0000-0000-00000000000b', true)$q$), '42501');
select t_eq('membro: passar uma despesa sua para a conta do outro', t_as('a', $q$update expenses set user_id = '00000000-0000-0000-0000-00000000000b' where user_id = '00000000-0000-0000-0000-00000000000a'$q$), '42501');
select t_eq('estranho: alterar expenses alheias', t_as('9', 'update expenses set valor = 0'), 'ok:0');
select t_eq('estranho: alterar couple_expenses', t_as('9', 'update couple_expenses set valor = 0'), 'ok:0');
select t_eq('estranho: apagar couple_expenses', t_as('9', 'delete from couple_expenses'), 'ok:0');
select t_eq('estranho: criar couple_expenses', t_as('9', 'insert into couple_expenses (couple_id) values (1)'), '42501');
select t_eq('estranho: recorrente noutro casal', t_as('9', 'insert into couple_recurring_expenses (couple_id, liquidado_auto) values (1, true)'), '42501');
select t_eq('estranho: recorrente pessoal em conta alheia', t_as('9', $q$insert into recurring_expenses (user_id, valor) values ('00000000-0000-0000-0000-00000000000b', 1)$q$), '42501');
select t_eq('recorrente pessoal: criar', t_as('b', $q$insert into recurring_expenses (user_id, valor) values ('00000000-0000-0000-0000-00000000000b', 1) returning *$q$), 'ok:1');
select t_eq('recorrente pessoal: passar para conta alheia', t_as('b', $q$update recurring_expenses set user_id = '00000000-0000-0000-0000-00000000000a'$q$), '42501');
select t_eq('recorrente pessoal: alterar', t_as('b', 'update recurring_expenses set valor = 2'), 'ok:1');
select t_eq('estranho: apagar recorrentes alheias', t_as('9', 'delete from recurring_expenses'), 'ok:0');
select t_eq('recorrente pessoal: apagar', t_as('b', 'delete from recurring_expenses'), 'ok:1');
select t_eq('membro: criar recorrente do casal', t_as('a', 'with n as (insert into couple_recurring_expenses (couple_id) values (1) returning id) select * from n'), 'ok:1');
select t_eq('membro: recorrente mudada para casal alheio', t_as('a', 'update couple_recurring_expenses set couple_id = 2'), '42501');
select t_eq('estranho: apagar casal', t_as('9', 'delete from couples'), 'ok:0');
select t_eq('estranho: ler casais', t_as('9', 'select * from couples'), 'ok:0');
select t_eq('estranho: helper interno', t_as('9', 'select private.lock_couple_expense(1)'), '42501');

-- Forjar um casal
select t_eq('forjar: casal já ativo', t_as('9', $q$insert into couples (user1_id, user1_email, user2_id, user2_email, status) values ('00000000-0000-0000-0000-000000000009', '9@t', '00000000-0000-0000-0000-00000000000b', 'b@t', 'active')$q$), 'PT403');
select t_eq('forjar: pendente com user2_id preenchido', t_as('9', $q$insert into couples (user1_id, user1_email, user2_id, user2_email, status) values ('00000000-0000-0000-0000-000000000009', '9@t', '00000000-0000-0000-0000-00000000000b', 'b@t', 'pending')$q$), 'PT403');
select t_eq('forjar: em nome de outra pessoa', t_as('9', $q$insert into couples (user1_id, user1_email, user2_email, status) values ('00000000-0000-0000-0000-00000000000b', 'b@t', '9@t', 'pending')$q$), 'PT403');
select t_eq('forjar: email do convidante falso', t_as('9', $q$insert into couples (user1_id, user1_email, user2_email, status) values ('00000000-0000-0000-0000-000000000009', 'a@t', 'b@t', 'pending')$q$), 'PT403');
select t_eq('forjar: convidante aceita sozinho', t_as('e', $q$update couples set status = 'active' where id = 3$q$), 'PT403');
select t_eq('forjar: convidante põe a vítima', t_as('e', $q$update couples set user2_id = '00000000-0000-0000-0000-00000000000b' where id = 3$q$), 'PT403');
select t_eq('forjar: convidante troca o email', t_as('e', $q$update couples set user2_email = 'e@t' where id = 3$q$), 'PT403');
select t_eq('forjar: membro troca o parceiro', t_as('a', $q$update couples set user2_id = '00000000-0000-0000-0000-00000000000c' where id = 1$q$), 'PT403');
select t_eq('forjar: reativar casal rejeitado', t_as('d', $q$update couples set status = 'active' where id = 2$q$), 'PT403');

-- Casal rejeitado ou pendente
select t_eq('rejeitado: sync', t_as('c', 'select sync_couple_expense(3)'), 'PT403');
select t_eq('rejeitado: delete', t_as('d', 'select delete_couple_expense(3)'), 'PT403');
select t_eq('pendente: criar despesa conjunta', t_as('e', 'insert into couple_expenses (couple_id) values (3)'), '42501');
select t_eq('pendente: criar recorrente', t_as('e', 'insert into couple_recurring_expenses (couple_id, liquidado_auto) values (3, true)'), '42501');
select t_eq('nada mudou', (select string_agg(user_id::text || valor, ',' order by id) from expenses),
  (select string_agg(u || v, ',') from (values ('00000000-0000-0000-0000-00000000000a', '6'), ('00000000-0000-0000-0000-00000000000b', '4'), ('00000000-0000-0000-0000-00000000000c', '4'), ('00000000-0000-0000-0000-00000000000b', '99')) t(u, v)));

-- Uso normal
select t_eq('membro: sync', t_as('b', 'select sync_couple_expense(1)'), 'ok:1');
select t_eq('membro: repetir não duplica', t_as('a', 'select sync_couple_expense(1)'), 'ok:1');
select t_eq('cópias certas', (select string_agg(right(user_id::text, 1) || valor || tipo || world || from_couple, ',' order by user_id) from expenses where couple_expense_id = 1), 'a6necessidadepessoaltrue,b4necessidadepessoaltrue');
select t_eq('membro: por liquidar não copia', t_as('a', 'select sync_couple_expense(2)'), 'ok:1');
select t_eq('sem cópias', (select count(*)::text from expenses where couple_expense_id = 2), '0');
select t_eq('membro: deixa de estar liquidada', t_as('a', 'update couple_expenses set liquidado = false where id = 1'), 'ok:1');
select t_eq('membro: sync apaga cópias', t_as('a', 'select sync_couple_expense(1)'), 'ok:1');
select t_eq('cópias apagadas', (select count(*)::text from expenses where couple_expense_id = 1), '0');
select t_eq('membro: criar despesa conjunta', t_as('a', $q$insert into couple_expenses (couple_id, descricao) values (1, 'nova') returning *$q$), 'ok:1');
select t_eq('membro: criar recorrente', t_as('b', 'insert into couple_recurring_expenses (couple_id) values (1) returning *'), 'ok:1');
select t_eq('membro: delete', t_as('b', 'select delete_couple_expense(2)'), 'ok:1');
select t_eq('despesa pessoal: criar', t_as('b', $q$insert into expenses (user_id, valor) values ('00000000-0000-0000-0000-00000000000b', 1) returning *$q$), 'ok:1');
select t_eq('despesa pessoal: apagar no passo 1', t_as('b', 'delete from expenses where valor = 1'), 'ok:1');
select t_eq('despesa pessoal: alterar', t_as('b', 'update expenses set valor = 98 where valor = 99'), 'ok:1');
select t_eq('convite: a própria pessoa vê só o seu', t_as('f', 'select * from couples'), 'ok:1');
select t_eq('convite: outra pessoa não o vê', t_as('9', 'select * from couples where id = 3'), 'ok:0');
select t_eq('convite: membro de outro casal não o vê', t_as('a', 'select * from couples where id <> 1'), 'ok:0');
select t_eq('convite: outra pessoa não o aceita', t_as('9', $q$update couples set user2_id = '00000000-0000-0000-0000-000000000009', status = 'active' where id = 3$q$), 'ok:0');
select t_eq('convite: outra pessoa não o rejeita', t_as('9', $q$update couples set status = 'rejected' where id = 3$q$), 'ok:0');
select t_eq('convite: anónimo não vê nenhum', t_as('anon', 'select * from couples'), 'ok:0');
select t_eq('convite: email por confirmar não vê', t_as('6', 'select * from couples'), 'ok:0');
select t_eq('convite: email por confirmar não aceita', t_as('6', $q$update couples set user2_id = '00000000-0000-0000-0000-000000000006', status = 'active' where id = 4$q$), 'ok:0');
select t_eq('convite: email antigo na sessão não vê', t_as('7', 'select * from couples'), 'ok:0');
select t_eq('convite: já rejeitado não se vê', t_as('5', 'select * from couples'), 'ok:0');
select t_eq('convite: convidado não troca quem convidou', t_as('f', $q$update couples set user2_id = '00000000-0000-0000-0000-00000000000f', user1_id = '00000000-0000-0000-0000-00000000000b' where id = 3$q$), 'PT403');
select t_eq('convite: convidado não põe outra pessoa', t_as('f', $q$update couples set user2_id = '00000000-0000-0000-0000-00000000000b', status = 'active' where id = 3$q$), 'PT403');
savepoint s;
select t_eq('convite: convidado não o apaga antes de responder', t_as('f', 'delete from couples where id = 3'), :'apagar_convite');
rollback to s;
select t_eq('convite: criar', t_as('9', $q$insert into couples (user1_id, user1_email, user2_email, status) values ('00000000-0000-0000-0000-000000000009', '9@t', '8@t', 'pending') returning *$q$), 'ok:1');
select t_eq('convite: abrir preenche user2_id', t_as('f', $q$update couples set user2_id = '00000000-0000-0000-0000-00000000000f' where id = 3$q$), 'ok:1');
select t_eq('convite: aceitar', t_as('f', $q$update couples set user2_id = '00000000-0000-0000-0000-00000000000f', status = 'active' where id = 3 returning *$q$), 'ok:1');
select t_eq('convite: aceite, vê o casal', t_as('f', $q$select * from couples where id = 3 and status = 'active'$q$), 'ok:1');
select t_eq('convite: outro rejeita', t_as('8', $q$update couples set user2_id = '00000000-0000-0000-0000-000000000008', status = 'rejected' where user2_email = '8@t'$q$), 'ok:1');
select t_eq('dissolver casal', t_as('a', 'delete from couples where id = 1'), 'ok:1');

-- Compatibilidade com a app e a tarefa diária atuais
select t_eq('app antiga: RPC antiga ainda responde', t_as('a', $q$select insert_couple_expense('00000000-0000-0000-0000-00000000000a', null, 'x', 1, 1, 'c', '2026-12-01', 't', 1)$q$), 'ok:1');
select t_eq('service role: altera casais', t_as('service', $q$update couples set status = 'active' where id = 2$q$), 'ok:1');
rollback;
