#!/usr/bin/env bash
# Testa as migrations num Postgres local descartável. Nunca liga a nada remoto.
# Precisa dos binários do Postgres: PG_BIN=/caminho/bin supabase/tests/run.sh
# Corre tudo duas vezes: com as políticas de produção e com o pior caso.
set -euo pipefail
cd "$(dirname "$0")/.."
PG_BIN="${PG_BIN:-$(ls -d /usr/lib/postgresql/*/bin | tail -1)}"
M1=migrations/20261230190000_couple_security_guards.sql
M2=migrations/20261230190100_couple_security_lockdown.sql

suite() {
  local mode="$1" D
  D="$(mktemp -d)"
  trap '"$PG_BIN/pg_ctl" -D "'"$D"'/data" stop -m immediate >/dev/null 2>&1 || true; rm -rf "'"$D"'"' EXIT
  "$PG_BIN/initdb" -D "$D/data" -U postgres -A trust >/dev/null 2>&1
  "$PG_BIN/pg_ctl" -D "$D/data" -o "-c listen_addresses='' -k $D" -l "$D/log" -w start >/dev/null
  # No pior caso, a regra larga deixa o convidado apagar o próprio convite.
  local apagar=ok:0; [ "$mode" = worst ] && apagar=ok:1
  run() {
    "$PG_BIN/psql" -X -q -t -h "$D" -U postgres -v ON_ERROR_STOP=1 -v apagar_convite="$apagar" -f "$1" 2>&1 >/dev/null |
      sed -E "s/^psql:[^ ]+ //; s/^NOTICE:  //; /skipping$|converted to/d; s/^/[$mode] /"
  }
  run tests/fixture.sql
  run "tests/policies_$mode.sql"
  run tests/before.sql
  run "tests/before_$mode.sql"
  # Sem outra regra de INSERT em expenses, o passo 1 tem de parar sem mudar nada.
  local base=regra_base; [ "$mode" = production ] && base=expenses_own
  echo "alter policy $base on public.expenses to service_role;" > "$D/a.sql"
  echo "alter policy $base on public.expenses to public;" > "$D/b.sql"
  run "$D/a.sql"
  echo "[$mode] A seguir é esperado um ERROR: o passo 1 tem de parar."
  if run "$M1"; then echo "[$mode] FALHOU: o passo 1 devia parar"; return 1; fi
  run "$D/b.sql"
  run tests/before.sql
  run "$M1"
  run tests/step1.sql
  run "$M2"
  run tests/step2.sql
  # Repetir o passo 1 depois do passo 2 não pode reabrir a RPC antiga.
  run "$M1"
  run tests/step2.sql
  # Desfazer e voltar a aplicar tem de funcionar.
  run "rollback/${M2#*/}"
  run "rollback/${M1#*/}"
  run "$M1"
  run "$M2"
  run tests/step2.sql
  echo "[$mode] Todos os testes passaram."
}

(set -e; suite production) & p1=$!
(set -e; suite worst) & p2=$!
r=0; wait $p1 || r=1; wait $p2 || r=1
exit $r
