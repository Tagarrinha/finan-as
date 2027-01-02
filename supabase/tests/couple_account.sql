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
select t_eq('conta: se falhar, não fica conta', (select count(*)::text from couple_account where couple_id = 3), '0');
rollback to s;

-- Avaria provocada do outro lado: a conta já foi criada e a ativação falha a seguir.
-- Os triggers AFTER correm por ordem alfabética, por isso zz_avaria corre depois.
create function pg_temp.avaria() returns trigger language plpgsql as $$
begin
  if not exists (select 1 from public.couple_account where couple_id = new.id) then
    raise exception 'a conta ainda não existia' using errcode = 'XX001';
  end if;
  raise exception 'avaria' using errcode = 'XX002';
end $$;
create trigger zz_avaria after update on couples for each row execute function pg_temp.avaria();
select t_eq('ativação: se falhar depois da conta, aceitar falha', t_as('f', pg_temp.aceitar()), 'XX002');
select t_eq('ativação: se falhar, continua pendente', (select status || ' ' || (user2_id is null) from couples where id = 3), 'pending true');
select t_eq('ativação: se falhar, a conta também é desfeita', (select count(*)::text from couple_account where couple_id = 3), '0');
rollback to s;

-- Recusas: nem casal ativo nem conta
select t_eq('recusa: estranho não aceita', t_as('9', replace(pg_temp.aceitar(), u('f')::text, u('9')::text)), 'ok:0');
select t_eq('recusa: quem convidou não aceita por si', t_as('e', $$update couples set status = 'active' where id = 3$$), 'PT403');
select t_eq('recusa: nada mudou', (select status || ' ' || (select count(*) from couple_account where couple_id = 3) from couples where id = 3), 'pending 0');
select t_eq('recusa: depois de rejeitar', t_as('f', replace(pg_temp.aceitar(), 'active', 'rejected')), 'ok:1');
select t_eq('recusa: já não aceita', t_as('f', pg_temp.aceitar()), 'PT403');
select t_eq('recusa: rejeitado continua sem conta', (select status || ' ' || (select count(*) from couple_account where couple_id = 3) from couples where id = 3), 'rejected 0');
rollback to s;
select t_eq('recusa: convite cancelado por quem convidou', t_as('e', 'delete from couples where id = 3'), 'ok:1');
select t_eq('recusa: aceitar um convite cancelado', t_as('f', pg_temp.aceitar()), 'ok:0');
rollback to s;

select t_eq('conta: aceitar de novo funciona', t_as('f', pg_temp.aceitar()), 'ok:1');
select t_eq('conta: criada a zeros', (select concat_ws('/', count(*), sum(saldo), sum(contribuicao_user1), sum(contribuicao_user2)) from couple_account where couple_id = 3), '1/0.00/0.00/0.00');
select t_eq(format('conta: %s vê a sua', q), t_as(q, 'select * from couple_account where couple_id = 3'), 'ok:1') from unnest(array['e', 'f']) q;
select t_eq(format('conta: %s não a vê', q), t_as(q, 'select * from couple_account where couple_id = 3'), 'ok:0') from unnest(array['9', 'a', 'anon']) q;
select t_eq('conta: membro grava contribuições', t_as('e', 'update couple_account set contribuicao_user1 = 5 where couple_id = 3'), 'ok:1');

-- Repetir o pedido, por exemplo com duplo clique ou depois de perder a resposta
select t_eq('repetir: aceitar outra vez não dá erro', t_as('f', pg_temp.aceitar()), 'ok:1');
select t_eq('repetir: uma só conta, com as contribuições intactas', (select count(*) || '/' || sum(contribuicao_user1) from couple_account where couple_id = 3), '1/5.00');
select t_eq('repetir: o casal continua igual', (select status || ' ' || (user2_id = u('f')) from couples where id = 3), 'active true');
select t_eq('repetir: rejeitar depois de aceitar é recusado', t_as('f', $$update couples set status = 'rejected' where id = 3$$), 'PT403');

select t_eq('conta: a app antiga não cria uma segunda', t_as('f', 'insert into couple_account (couple_id) values (3)'), '23505');
select t_eq('conta: rejeitar não cria', t_as('service', 'update couples set status = ''rejected'' where id = 4'), 'ok:1');
select t_eq('conta: nenhum casal ativo sem conta', (select count(*)::text from couples c
  where status = 'active' and not exists (select 1 from couple_account a where a.couple_id = c.id)), '0');
select t_eq('conta: dissolver o casal', t_as('a', 'delete from couples where id = 1'), 'ok:1');
select t_eq('conta: apagada com o casal', (select count(*)::text from couple_account where couple_id = 1), '0');
rollback;
