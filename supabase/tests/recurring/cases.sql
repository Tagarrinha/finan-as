-- Cada bloco desfaz o que fez.

-- ---------- Quem pode executar ----------
begin;
select t_eq(r || ': recorrente pessoal', t_as(r, $q$select process_recurring_expense(1, '2026-12-30', '2026-12-30', '2027-01-30')$q$), '42501') from unnest(array['anon', 'authenticated']) r;
select t_eq(r || ': recorrente do casal', t_as(r, $q$select process_couple_recurring_expense(1, '2026-12-30', '2026-12-30', '2027-01-30', 'm')$q$), '42501') from unnest(array['anon', 'authenticated']) r;
select t_eq('nada criado', (select count(*)::text from expenses), '0');
rollback;

-- ---------- Pessoais ----------
begin;
select t_eq('pessoal: cria', t_as('service_role', $q$select process_recurring_expense(1, '2026-12-30', '2026-12-30', '2027-01-30')$q$), 'created');
select t_eq('pessoal: despesa certa', (select concat_ws('|', right(user_id::text, 1), descricao, valor, cat, subcat, tipo, data, world, from_couple) from expenses), 'a|ginásio|30|saude||desejo|2026-12-30|pessoal|f');
select t_eq('pessoal: data avançou', (select proxima_data::text from recurring_expenses where id = 1), '2027-01-30');
select t_eq('pessoal: repetir o mesmo pedido', t_as('service_role', $q$select process_recurring_expense(1, '2026-12-30', '2026-12-30', '2027-01-30')$q$), 'skipped');
select t_eq('pessoal: continua uma', (select count(*)::text from expenses), '1');
rollback;

begin;
select t_eq('atraso: cria a primeira', t_as('service_role', $q$select process_recurring_expense(2, '2026-10-30', '2026-12-30', '2026-11-30')$q$), 'created');
select t_eq('atraso: segunda execução no mesmo dia', t_as('service_role', $q$select process_recurring_expense(2, '2026-11-30', '2026-12-30', '2026-12-30')$q$), 'skipped');
select t_eq('atraso: não perde a data seguinte', (select proxima_data::text from recurring_expenses where id = 2), '2026-11-30');
select t_eq('atraso: no dia seguinte cria a próxima', t_as('service_role', $q$select process_recurring_expense(2, '2026-11-30', '2026-12-31', '2026-12-30')$q$), 'created');
select t_eq('atraso: duas despesas', (select count(*)::text from expenses), '2');
rollback;

begin;
insert into expenses (user_id, descricao, valor, data, world) values ('00000000-0000-0000-0000-00000000000a', 'ginásio', 30, '2026-12-30', 'pessoal');
select t_eq('registada à mão hoje: não duplica', t_as('service_role', $q$select process_recurring_expense(1, '2026-12-30', '2026-12-30', '2027-01-30')$q$), 'already_registered');
select t_eq('registada à mão hoje: uma despesa, data avançada', (select count(*) || ' ' || (select proxima_data from recurring_expenses where id = 1) from expenses), '1 2027-01-30');
rollback;

begin;
select t_eq('ainda não venceu', t_as('service_role', $q$select process_recurring_expense(1, '2026-12-30', '2026-12-29', '2027-01-30')$q$), 'skipped');
select t_eq('data que não avança', t_as('service_role', $q$select process_recurring_expense(1, '2026-12-30', '2026-12-30', '2026-12-30')$q$), '22023');
update recurring_expenses set ativa = false where id = 1;
select t_eq('desativada entretanto', t_as('service_role', $q$select process_recurring_expense(1, '2026-12-30', '2026-12-30', '2027-01-30')$q$), 'skipped');
select t_eq('nada criado', (select count(*)::text from expenses), '0');
rollback;

begin;
alter table recurring_expenses add constraint falha check (proxima_data < '2027-01-01');
select t_eq('falha ao avançar a data', t_as('service_role', $q$select process_recurring_expense(1, '2026-12-30', '2026-12-30', '2027-01-30')$q$), '23514');
select t_eq('falha ao avançar a data: despesa desfeita', (select count(*)::text from expenses), '0');
alter table recurring_expenses drop constraint falha;
select t_eq('nova tentativa: cria', t_as('service_role', $q$select process_recurring_expense(1, '2026-12-30', '2026-12-30', '2027-01-30')$q$), 'created');
rollback;

-- ---------- Casal ----------
begin;
select t_eq('casal: cria', t_as('service_role', $q$select process_couple_recurring_expense(1, '2026-12-30', '2026-12-30', '2027-01-30', 'aviso')$q$), 'created');
select t_eq('casal: despesa certa', (select concat_ws('|', couple_id, right(created_by::text, 1), descricao, valor, subcat, data, split_user1::float, split_user2::float, right(pago_por::text, 1), liquidado) from couple_expenses), '1|a|renda|10.01||2026-12-30|5.005|5.005|a|t');
select t_eq('casal: cópias certas', (select string_agg(concat_ws('|', right(user_id::text, 1), valor::float, subcat, data, tipo, world, from_couple, couple_expense_id = (select id from couple_expenses)), ',' order by user_id) from expenses), 'a|5.005|👫 Casal|2026-12-30|necessidade|pessoal|t|t,b|5.005|👫 Casal|2026-12-30|necessidade|pessoal|t|t');
select t_eq('casal: avisos', (select string_agg(right(user_id::text, 1) || tipo || mensagem || lida, ',' order by user_id) from notifications), 'arecorrente_autoavisofalse,brecorrente_autoavisofalse');
select t_eq('casal: repetir o mesmo pedido', t_as('service_role', $q$select process_couple_recurring_expense(1, '2026-12-30', '2026-12-30', '2027-01-30', 'aviso')$q$), 'skipped');
select t_eq('casal: continua uma', (select count(*) || ' ' || (select count(*) from expenses) from couple_expenses), '1 2');
rollback;

begin;
select t_eq('por liquidar: cria', t_as('service_role', $q$select process_couple_recurring_expense(2, '2026-12-30', '2026-12-30', '2027-01-30', 'aviso')$q$), 'created');
select t_eq('por liquidar: sem cópias, partes certas', (select split_user1 || ' ' || split_user2 || ' ' || liquidado || ' ' || (select count(*) from expenses) from couple_expenses), '6 4 false 0');
select t_eq('casal inativo', t_as('service_role', $q$select process_couple_recurring_expense(3, '2026-12-30', '2026-12-30', '2027-01-30', 'aviso')$q$), 'skipped');
rollback;

begin;
insert into couple_expenses (couple_id, descricao, valor, data) values (1, 'renda', 10.01, '2026-12-30');
select t_eq('casal: registada à mão hoje', t_as('service_role', $q$select process_couple_recurring_expense(1, '2026-12-30', '2026-12-30', '2027-01-30', 'aviso')$q$), 'already_registered');
select t_eq('casal: registada à mão, sem cópias nem avisos novos', (select count(*) || ' ' || (select count(*) from expenses) || ' ' || (select count(*) from notifications) from couple_expenses), '1 0 0');
rollback;

begin;
alter table expenses add constraint falha check (user_id <> '00000000-0000-0000-0000-00000000000b');
select t_eq('casal: falha na cópia do segundo membro', t_as('service_role', $q$select process_couple_recurring_expense(1, '2026-12-30', '2026-12-30', '2027-01-30', 'aviso')$q$), '23514');
select t_eq('casal: tudo desfeito', (select count(*) || ' ' || (select count(*) from expenses) || ' ' || (select count(*) from notifications) || ' ' || (select proxima_data from couple_recurring_expenses where id = 1) from couple_expenses), '0 0 0 2026-12-30');
rollback;

begin;
alter table notifications add constraint falha check (lida);
select t_eq('casal: aviso falha, despesa fica', t_as('service_role', $q$select process_couple_recurring_expense(1, '2026-12-30', '2026-12-30', '2027-01-30', 'aviso')$q$), 'created_without_notification');
select t_eq('casal: despesa e cópias', (select count(*) || ' ' || (select count(*) from expenses) from couple_expenses), '1 2');
rollback;

-- Casal ativo sem user2: só a cópia e o aviso de user1.
begin;
update couples set user2_id = null where id = 1;
select t_eq('sem user2: cria', t_as('service_role', $q$select process_couple_recurring_expense(1, '2026-12-30', '2026-12-30', '2027-01-30', 'aviso')$q$), 'created');
select t_eq('sem user2: só a cópia de user1', (select string_agg(right(user_id::text, 1) || valor::float, ',') from expenses), 'a5.005');
select t_eq('sem user2: só o aviso de user1', (select string_agg(right(user_id::text, 1), ',') from notifications), 'a');
rollback;

begin;
update couples set user1_id = null where id = 1;
select t_eq('sem user1: recusa', t_as('service_role', $q$select process_couple_recurring_expense(1, '2026-12-30', '2026-12-30', '2027-01-30', 'aviso')$q$), '23502');
select t_eq('sem user1: tudo desfeito', (select count(*) || ' ' || (select count(*) from expenses) from couple_expenses), '0 0');
rollback;

-- notifications.couple_id (integer) recebe couples.id (bigint).
begin;
insert into couples (id, user1_id, user2_id, status) values
  (2147483647, '00000000-0000-0000-0000-00000000000e', '00000000-0000-0000-0000-00000000000f', 'active'),
  (2147483648, '00000000-0000-0000-0000-00000000000e', '00000000-0000-0000-0000-00000000000f', 'active');
insert into couple_recurring_expenses (id, couple_id, descricao, valor, cat, frequencia, proxima_data, liquidado_auto)
  values (11, 2147483647, 'max', 10, 'casa', 'mensal', '2026-12-30', true), (12, 2147483648, 'acima', 10, 'casa', 'mensal', '2026-12-30', true);
select t_eq('couple_id: maior integer', t_as('service_role', $q$select process_couple_recurring_expense(11, '2026-12-30', '2026-12-30', '2027-01-30', 'aviso')$q$), 'created');
select t_eq('couple_id: avisos gravados', (select count(*)::text from notifications where couple_id = 2147483647), '2');
select t_eq('couple_id: acima de integer, só o aviso falha', t_as('service_role', $q$select process_couple_recurring_expense(12, '2026-12-30', '2026-12-30', '2027-01-30', 'aviso')$q$), 'created_without_notification');
select t_eq('couple_id: despesas e cópias dos dois casais', (select count(*) || ' ' || (select count(*) from expenses) from couple_expenses), '2 4');
rollback;

-- Assinaturas e permissões finais.
select t_eq('assinaturas', (select string_agg(oid::regprocedure::text, ' ' order by proname) from pg_proc where proname like 'process\_%'),
  'process_couple_recurring_expense(bigint,date,date,date,text) process_recurring_expense(bigint,date,date,date)');
select t_eq('permissões de ' || r, (select string_agg(has_function_privilege(r, oid, 'execute')::text, ' ') from pg_proc where proname like 'process\_%'), w)
from (values ('anon', 'false false'), ('authenticated', 'false false'), ('service_role', 'true true')) as x (r, w);

-- ---------- liquidado_auto = false: nada nas contas pessoais até alguém liquidar ----------
begin;
select t_eq('por liquidar: cria', t_as('service_role', $q$select process_couple_recurring_expense(2, '2026-12-30', '2026-12-30', '2027-01-30', 'aguarda')$q$), 'created');
select t_eq('por liquidar: despesa certa', (select concat_ws('|', couple_id, right(created_by::text, 1), descricao, valor, cat, subcat, tipo, data, split_user1, split_user2, right(pago_por::text, 1), liquidado) from couple_expenses), '1|a|luz|10|casa||desejo|2026-12-30|6|4|a|f');
select t_eq('por liquidar: avisa os dois, sem cópias, data avançada', (select count(*) || ' ' || (select count(*) from expenses) || ' ' || (select proxima_data from couple_recurring_expenses where id = 2) from notifications where mensagem = 'aguarda'), '2 0 2027-01-30');
-- O que a app faz em "liquidar": marca a despesa e chama insert_couple_expense.
update couple_expenses set liquidado = true;
select insert_couple_expense(c.user1_id, c.user2_id, e.descricao, e.split_user1, e.split_user2, e.cat, e.data, coalesce(nullif(e.tipo, ''), 'necessidade'), e.id)
from couple_expenses e join couples c on c.id = e.couple_id;
select t_eq('liquidação manual: uma cópia por membro, ligada à despesa', (select string_agg(concat_ws('|', right(user_id::text, 1), descricao, valor, data, tipo, from_couple, couple_expense_id = (select id from couple_expenses)), ',' order by user_id) from expenses), 'a|luz|6|2026-12-30|desejo|t|t,b|luz|4|2026-12-30|desejo|t|t');
select t_eq('liquidação manual: a tarefa não volta a criar', t_as('service_role', $q$select process_couple_recurring_expense(2, '2027-01-30', '2026-12-30', '2027-02-28', 'aguarda')$q$), 'skipped');
select t_eq('liquidação manual: continua uma despesa e duas cópias', (select count(*) || ' ' || (select count(*) from expenses) from couple_expenses), '1 2');
rollback;

begin;
update couple_recurring_expenses set liquidado_auto = null where id = 2;
select t_eq('liquidado_auto vazio: cria', t_as('service_role', $q$select process_couple_recurring_expense(2, '2026-12-30', '2026-12-30', '2027-01-30', 'aguarda')$q$), 'created');
select t_eq('liquidado_auto vazio: fica por liquidar, sem cópias', (select (liquidado is not true) || ' ' || (select count(*) from expenses) from couple_expenses), 'true 0');
rollback;
