begin;
select t_eq('ANTES: estranho cria recorrente pessoal na conta da vítima', t_as('9', i_rec('b')), 'ok:1');
select t_eq('ANTES: passar uma despesa minha para a conta da vítima', t_as('a', format('update expenses set user_id = %L where user_id = %L', u('b'), u('a'))), 'ok:1');
rollback;
