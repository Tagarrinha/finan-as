-- Só leitura. Devolve uma única célula de texto com o esquema das seis tabelas que as
-- tarefas diárias usam e o código de insert_couple_expense. Não lê despesas nem
-- dados de utilizadores.
with t as (
  select c.oid, c.relname from pg_class c
  where c.relnamespace = 'public'::regnamespace and c.relname in
    ('recurring_expenses', 'couple_recurring_expenses', 'expenses', 'couple_expenses', 'couples', 'notifications')
), linhas as (
  select 1 as o, relname, attnum::int as n, format('%s.%s %s%s%s', relname, attname, format_type(atttypid, atttypmod),
    case when attnotnull then ' not null' else '' end,
    coalesce(' default ' || pg_get_expr(d.adbin, d.adrelid), '')) as linha
  from t join pg_attribute a on a.attrelid = t.oid and a.attnum > 0 and not a.attisdropped
  left join pg_attrdef d on d.adrelid = t.oid and d.adnum = a.attnum
  union all
  select 2, relname, 0, format('%s constraint %s', relname, pg_get_constraintdef(k.oid))
  from t join pg_constraint k on k.conrelid = t.oid
  union all
  select 3, relname, 0, pg_get_indexdef(i.indexrelid) from t join pg_index i on i.indrelid = t.oid where i.indisunique
  union all
  select 4, relname, 0, pg_get_triggerdef(g.oid) from t join pg_trigger g on g.tgrelid = t.oid where not g.tgisinternal
  union all
  select 5, '', 0, pg_get_functiondef(p.oid) from pg_proc p
  where p.pronamespace = 'public'::regnamespace and p.proname = 'insert_couple_expense'
)
select string_agg(linha, E'\n' order by o, relname, n, linha) as esquema from linhas;
