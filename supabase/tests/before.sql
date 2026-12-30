-- Prova que o ponto de partida é vulnerável (senão os testes não provam nada).
begin;
select t_eq('ANTES: anónimo escreve pela RPC antiga', t_as('anon', $q$select insert_couple_expense('00000000-0000-0000-0000-00000000000b', null, 'x', 1, 1, 'c', '2026-12-01', 't', 1)$q$), 'ok:1');
select t_eq('ANTES: estranho insere em conta alheia', t_as('9', $q$insert into expenses (user_id, from_couple) values ('00000000-0000-0000-0000-00000000000b', true)$q$), 'ok:1');
select t_eq('ANTES: estranho cria casal ativo com a vítima', t_as('9', $q$insert into couples (user1_id, user2_id, status) values ('00000000-0000-0000-0000-000000000009', '00000000-0000-0000-0000-00000000000b', 'active')$q$), 'ok:1');
select t_eq('ANTES: estranho cria recorrente pessoal na conta da vítima', t_as('9', $q$insert into recurring_expenses (user_id, valor) values ('00000000-0000-0000-0000-00000000000b', 1)$q$), 'ok:1');
rollback;
