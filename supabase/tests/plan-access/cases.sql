-- 42501 é "permission denied". Cada comando é desfeito, por isso a ordem não conta.
-- Utilizador normal, com a sua própria sessão, e pedido sem sessão.
select t_eq(format('%s (%s) não escreve: %s', papel, pessoa, cmd), t_as(papel, u(pessoa), cmd), '42501')
from (values ('authenticated', 'a'), ('authenticated', 'b'), ('authenticated', 'c'), ('anon', null)) p (papel, pessoa)
cross join lateral (values
  ('update profiles set is_beta = true'),
  ('update profiles set is_beta = false'),
  ('update profiles set is_beta = null'),
  ('update profiles set created_at = now()'),
  ('update profiles set name = ''x'''),
  ('delete from profiles'),
  ('truncate profiles'),
  (format('insert into profiles (id, name, is_beta) values (%L, ''x'', true)', u(coalesce(pessoa, 'a')))),
  (format('insert into profiles (id, name, is_beta) values (%L, ''x'', true) on conflict (id) do update set is_beta = true', u(coalesce(pessoa, 'a')))),
  ('update subscriptions set plan = ''premium'', status = ''active'''),
  ('update subscriptions set trial_ends_at = now() + interval ''1 year'''),
  ('delete from subscriptions'),
  ('truncate subscriptions'),
  (format('insert into subscriptions (user_id, plan, status) values (%L, ''premium'', ''active'') on conflict (user_id) do update set plan = ''premium''', u(coalesce(pessoa, 'a'))))
) c (cmd);

-- A leitura de que a app precisa continua igual, e só das próprias linhas.
select t_eq(pessoa || ' lê só o seu perfil', t_as('authenticated', u(pessoa), 'select name, is_beta, created_at from profiles'), 'ok:1'),
       t_eq(pessoa || ' lê só a sua subscrição', t_as('authenticated', u(pessoa), 'select plan, status, trial_ends_at from subscriptions'), 'ok:1'),
       t_eq(pessoa || ' não lê o perfil de outra pessoa', t_as('authenticated', u(pessoa), format('select 1 from profiles where id <> %L', u(pessoa))), 'ok:0')
from unnest(array['a', 'b', 'c']) pessoa;
select t_eq('sem sessão não lê perfis', t_as('anon', null, 'select 1 from profiles'), 'ok:0');

-- Mecanismos legítimos.
select t_eq(papel || ' dá acesso beta', t_as(papel, null, format('update profiles set is_beta = true where id = %L', u('a'))), 'ok:1'),
       t_eq(papel || ' retira acesso beta', t_as(papel, null, format('update profiles set is_beta = false where id = %L', u('b'))), 'ok:1'),
       t_eq(papel || ' grava uma subscrição', t_as(papel, null, format('insert into subscriptions (user_id, plan, status) values (%L, ''premium'', ''active'') on conflict (user_id) do update set plan = excluded.plan, status = excluded.status', u('a'))), 'ok:1')
from unnest(array['postgres', 'service_role']) papel;

-- O registo ignora campos a mais nos metadados, que são escolhidos por quem se regista.
set role supabase_auth_admin;
insert into auth.users (id, email, raw_user_meta_data) values ('00000000-0000-0000-0000-00000000000d', 'd@t', '{"name": "Dina", "is_beta": true, "plan": "premium"}');
reset role;
select t_eq('registo: perfil sem beta e trial de 14 dias', concat_ws(' ', p.name, p.is_beta, s.plan, s.status, (s.trial_ends_at::date - now()::date)), 'Dina f free trial 14')
from profiles p join subscriptions s on s.user_id = p.id where p.id = u('d');
set role supabase_auth_admin;
delete from auth.users where email = 'd@t';
reset role;
select t_eq('eliminar a conta elimina perfil e subscrição', (select count(*) from profiles where id = u('d')) + (select count(*) from subscriptions where user_id = u('d')) || '', '0');

-- No fim, o acesso de cada pessoa é o inicial.
select t_eq('estado final inalterado', string_agg(concat_ws(' ', right(p.id::text, 1), p.is_beta, s.plan, s.status), ', ' order by p.id), 'a f free trial, b t free trial, c f premium active')
from profiles p join subscriptions s on s.user_id = p.id;
