-- A conta conjunta nasce com o casal, na mesma transação. Corre depois do passo 1.
begin;
create function pg_temp.aceitar() returns text language sql as
  $$ select format('update couples set user2_id = %L, status = ''active'' where id = 3', u('f')) $$;
select t_eq('conta: casal já ativo recebeu uma', (select count(*)::text from couple_account where couple_id = 1), '1');
select t_eq('conta: pendentes e rejeitados não têm', (select count(*)::text from couple_account where couple_id <> 1), '0');
select t_eq('conta: ninguém chama a função por fora', t_as('f', 'select private.create_couple_account()'), '42501');

-- Avaria provocada: a conta não pode ser criada
savepoint s;
alter table couple_account add constraint avaria check (false) not valid;
select t_eq('conta: se falhar, aceitar falha', t_as('f', pg_temp.aceitar()), '23514');
select t_eq('conta: se falhar, continua pendente', (select status || ' ' || (user2_id is null) from couples where id = 3), 'pending true');
rollback to s;

select t_eq('conta: aceitar de novo funciona', t_as('f', pg_temp.aceitar()), 'ok:1');
select t_eq('conta: criada a zeros', (select concat_ws('/', count(*), sum(saldo), sum(contribuicao_user1), sum(contribuicao_user2)) from couple_account where couple_id = 3), '1/0.00/0.00/0.00');
select t_eq(format('conta: %s vê a sua', q), t_as(q, 'select * from couple_account where couple_id = 3'), 'ok:1') from unnest(array['e', 'f']) q;
select t_eq(format('conta: %s não a vê', q), t_as(q, 'select * from couple_account where couple_id = 3'), 'ok:0') from unnest(array['9', 'a', 'anon']) q;
select t_eq('conta: membro grava contribuições', t_as('e', 'update couple_account set contribuicao_user1 = 5 where couple_id = 3'), 'ok:1');
select t_eq('conta: a app antiga não cria uma segunda', t_as('f', 'insert into couple_account (couple_id) values (3)'), '23505');
select t_eq('conta: rejeitar não cria', t_as('service', 'update couples set status = ''rejected'' where id = 4'), 'ok:1');
select t_eq('conta: nenhum casal ativo sem conta', (select count(*)::text from couples c
  where status = 'active' and not exists (select 1 from couple_account a where a.couple_id = c.id)), '0');
select t_eq('conta: dissolver o casal', t_as('a', 'delete from couples where id = 1'), 'ok:1');
select t_eq('conta: apagada com o casal', (select count(*)::text from couple_account where couple_id = 1), '0');
rollback;
