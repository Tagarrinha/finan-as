-- Prova que o ponto de partida é vulnerável (senão os testes não provam nada).
begin;
select t_eq('ANTES: anónimo escreve pela RPC antiga', t_as('anon', old_rpc()), 'ok:1');
select t_eq('ANTES: estranho insere em conta alheia', t_as('9', replace(i_exp('b', 1, true), ' returning *', '')), 'ok:1');
select t_eq('ANTES: estranho cria casal ativo com a vítima', t_as('9', i_couple('9', '9@t', 'b', 'b@t', 'active')), 'ok:1');
rollback;
