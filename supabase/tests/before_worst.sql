begin;
select t_eq('ANTES: estranho cria recorrente pessoal na conta da vítima', t_as('9', $q$insert into recurring_expenses (user_id, valor) values ('00000000-0000-0000-0000-00000000000b', 1)$q$), 'ok:1');
select t_eq('ANTES: passar uma despesa minha para a conta da vítima', t_as('a', $q$update expenses set user_id = '00000000-0000-0000-0000-00000000000b' where couple_expense_id = 1 and user_id = '00000000-0000-0000-0000-00000000000a'$q$), 'ok:1');
rollback;
