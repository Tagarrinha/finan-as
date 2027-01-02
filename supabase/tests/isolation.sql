-- Cada pessoa contra cada tabela, com todas as operações. Corre depois de cada passo.
begin;
create temp table antes as
  select 'couples' t, to_jsonb(x) j from couples x union all select 'couple_expenses', to_jsonb(x) from couple_expenses x
  union all select 'couple_recurring_expenses', to_jsonb(x) from couple_recurring_expenses x
  union all select 'expenses', to_jsonb(x) from expenses x union all select 'recurring_expenses', to_jsonb(x) from recurring_expenses x;

-- 9: estranho. c e d: casal rejeitado (só veem o próprio casal). anon: sem sessão.
select t_eq(format('isolamento: %s, %s em %s', quem, op, tab), t_as(quem, format(sql, tab)), 'ok:0')
from unnest(array['9', 'anon', '6', '7']) quem,
     unnest(array['couples', 'couple_expenses', 'couple_recurring_expenses', 'expenses', 'recurring_expenses']) tab,
     (values ('consultar', 'select * from %s'), ('editar', 'update %s set created_at = now()'), ('apagar', 'delete from %s')) o (op, sql);
select t_eq('isolamento: rejeitado não vê despesas do casal', t_as(q, 'select * from couple_expenses'), 'ok:0') from unnest(array['c', 'd']) q;
select t_eq('isolamento: parceiro não vê despesas do outro', t_as('a', format('select * from expenses where user_id <> %L', u('a'))), 'ok:0');
select t_eq('isolamento: parceiro não vê recorrentes do outro', t_as('a', 'select * from recurring_expenses'), 'ok:0');
select t_eq('isolamento: parceiro não edita despesas do outro', t_as('a', format('update expenses set valor = 0 where user_id = %L', u('b'))), 'ok:0');

-- Campos do convite e do casal que ninguém pode mudar
select t_eq(format('campos: membro não muda %s', c), t_as('a', format('update couples set %I = %s where id = 1', c, v)), 'PT403')
from (values ('created_at', 'now() + interval ''1 year'''), ('user1_email', '''z@t'''), ('user2_email', '''z@t'''), ('id', '77'),
             ('status', '''pending'''), ('user2_id', 'null'), ('user1_id', quote_literal(u('9')))) x (c, v);
select t_eq(format('campos: convidado não muda %s', c), t_as('f', format('update couples set user2_id = %L, status = ''active'', %I = %s where id = 3', u('f'), c, v)), 'PT403')
from (values ('created_at', 'now() + interval ''1 year'''), ('user1_email', '''z@t'''), ('user2_email', '''z@t'''), ('id', '77'), ('user1_id', quote_literal(u('9')))) x (c, v);

-- Emails
select t_eq(format('email: convite para %L recusado', e), t_as('9', i_couple('9', '9@t', null, e, 'pending')), 'PT403')
from unnest(array['F@T', ' f@t', 'f@t ', '', null, '9@t']) e;
select t_eq('email: convite de quem não confirmou', t_as('6', i_couple('6', '6@t', null, 'b@t', 'pending')), 'PT403');
select t_eq('email: carateres especiais não são padrões', t_as('9', i_couple('9', '9@t', null, '%', 'pending')), 'ok:1');
select t_eq('email: % não abre o convite a ninguém', t_as('5', 'select * from couples'), 'ok:0');
select t_eq('email: sessão com email forjado não conta', (select public.t_as_email('9', 'f@t', 'select * from couples where id = 3')), 'ok:0');

-- Upsert não contorna o trigger
select t_eq('upsert: ativar por on conflict', t_as('e', format('insert into couples (id, user1_id, user1_email, user2_email, status) values (3, %L, ''e@t'', ''f@t'', ''pending'') on conflict (id) do update set status = ''active''', u('e'))), 'PT403');
select t_eq('upsert: tomar uma despesa alheia', t_as('9', format('insert into expenses (id, user_id, descricao, valor, cat, data, tipo, world) select 4, %L, ''x'', 0, ''c'', ''2026-12-01'', ''desejo'', ''pessoal'' on conflict (id) do update set valor = 0', u('9'))), '42501');
select t_eq('data do convite é a do servidor', t_as('9', format('insert into couples (user1_id, user1_email, user2_email, created_at) values (%L, ''9@t'', ''1@t'', ''2099-01-01'')', u('9'))), 'ok:1');
select t_eq('data do convite não fica no futuro', (select count(*)::text from couples where created_at > now()), '0');
select t_eq('sync com ID nulo', t_as('9', 'select sync_couple_expense(null)'), 'PT404');

delete from couples where user1_id = u('9');
select t_eq('isolamento: nada mudou nas cinco tabelas', (select count(*)::text from (
  (select * from antes except (
    select 'couples', to_jsonb(x) from couples x union all select 'couple_expenses', to_jsonb(x) from couple_expenses x
    union all select 'couple_recurring_expenses', to_jsonb(x) from couple_recurring_expenses x
    union all select 'expenses', to_jsonb(x) from expenses x union all select 'recurring_expenses', to_jsonb(x) from recurring_expenses x))) d), '0');
rollback;
