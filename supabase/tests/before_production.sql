-- Reproduz o problema dos convites com a política real couples_members.
begin;
select t_eq('ANTES: convidado não vê o convite', t_as('f', 'select * from couples'), 'ok:0');
select t_eq('ANTES: convidado não consegue aceitar', t_as('f', $q$update couples set user2_id = '00000000-0000-0000-0000-00000000000f', status = 'active' where id = 3$q$), 'ok:0');
select t_eq('ANTES: quem convida consegue ativar sozinho', t_as('e', $q$update couples set status = 'active' where id = 3$q$), 'ok:1');
rollback;
