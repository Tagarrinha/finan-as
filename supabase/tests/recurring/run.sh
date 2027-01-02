#!/usr/bin/env bash
# Testa a migration das tarefas diárias num Postgres local descartável. Nunca liga a
# nada remoto. O Postgres não corre como root: usar um utilizador normal.
# PG_BIN=/caminho/bin supabase/tests/recurring/run.sh
set -euo pipefail
cd "$(dirname "$0")"
PG_BIN="${PG_BIN:-$(ls -d /usr/lib/postgresql/*/bin | tail -1)}"
M=../../migrations/20261230200000_recurring_runs.sql
R=../../rollback/20261230200000_recurring_runs.sql
D="$(mktemp -d)"
trap '"$PG_BIN/pg_ctl" -D "$D/data" stop -m immediate >/dev/null 2>&1 || true; rm -rf "$D"' EXIT
"$PG_BIN/initdb" -D "$D/data" -U postgres -A trust >/dev/null
"$PG_BIN/pg_ctl" -D "$D/data" -o "-c listen_addresses='' -k $D" -l "$D/log" -w start >/dev/null
sql() { "$PG_BIN/psql" -X -q -At -h "$D" -U postgres -v ON_ERROR_STOP=1 "$@"; }
run() { sql -f "$1" 2>&1 >/dev/null | sed -E 's/^psql:[^ ]+ //; s/^NOTICE:  //'; }

run fixture.sql

# Sem as permissões de que as funções precisam, a migration para sem mudar nada.
sql -c 'revoke update on couples from service_role'
if run "$M"; then echo "FALHOU: a migration devia parar"; exit 1; fi
[ -z "$(sql -c "select 1 from pg_proc where proname = 'process_recurring_expense'")" ]
sql -c 'grant update on couples to service_role'
echo "ok  a migration para se faltar uma permissão"
run "$M"
run cases.sql

# Dez chamadas ao mesmo tempo para a mesma recorrente: só uma pode criar.
# Uma sessão segura a linha até as dez estarem à espera, para haver mesmo corrida.
race() { # tabela, chamada
  sql -c "begin; select 1 from $1 where descricao = 'concorrente' for update; select pg_sleep(2); commit" >/dev/null &
  sleep 0.5
  for i in $(seq 10); do sql -c "set role service_role; $2" > "$D/race.$i" & done
  sleep 0.8
  waiting="$(sql -c "select count(*) from pg_stat_activity where wait_event_type = 'Lock'")"
  wait
  [ "$waiting" = 10 ] || { echo "FALHOU: só $waiting chamadas estavam à espera"; exit 1; }
  got="$(cat "$D"/race.* | sort | uniq -c | xargs)"
  [ "$got" = "1 created 9 skipped" ] || { echo "FALHOU $1 em simultâneo: $got"; exit 1; }
  echo "ok  $1: 10 chamadas simultâneas, $got"
}
race recurring_expenses "select process_recurring_expense(3, '2026-12-30', '2026-12-30', '2027-01-30')"
race couple_recurring_expenses "select process_couple_recurring_expense(4, '2026-12-30', '2026-12-30', '2027-01-30', 'm')"
got="$(sql -c "select (select count(*) from couple_expenses) || ' ' || (select count(*) from expenses) || ' ' || (select count(*) from notifications)")"
[ "$got" = "1 3 2" ] || { echo "FALHOU: linhas criadas em simultâneo: $got"; exit 1; }
echo "ok  uma despesa pessoal, uma conjunta, duas cópias e dois avisos"

# Repetir a migration, desfazer e voltar a aplicar tem de funcionar.
sql -c "truncate expenses, couple_expenses, notifications; update recurring_expenses set proxima_data = '2026-12-30' where id = 3" >/dev/null
run "$M"; run "$R"; run "$M"; run cases.sql >/dev/null
echo "ok  repetir, desfazer e voltar a aplicar"
echo "Todos os testes passaram."
