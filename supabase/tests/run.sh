#!/usr/bin/env bash
# Testa as migrations num Postgres local descartável. Nunca liga a nada remoto.
# Precisa dos binários do Postgres: PG_BIN=/caminho/bin supabase/tests/run.sh
set -euo pipefail
cd "$(dirname "$0")/.."
PG_BIN="${PG_BIN:-$(ls -d /usr/lib/postgresql/*/bin | tail -1)}"
D="$(mktemp -d)"
trap '"$PG_BIN/pg_ctl" -D "$D/data" stop -m immediate >/dev/null 2>&1 || true; rm -rf "$D"' EXIT
"$PG_BIN/initdb" -D "$D/data" -U postgres -A trust >/dev/null
"$PG_BIN/pg_ctl" -D "$D/data" -o "-c listen_addresses='' -k $D" -l "$D/log" -w start >/dev/null
run() { "$PG_BIN/psql" -X -q -t -h "$D" -U postgres -v ON_ERROR_STOP=1 -f "$1" 2>&1 >/dev/null | sed -E 's/^psql:[^ ]+ //; s/^NOTICE:  //' ; }
run tests/fixture.sql
run tests/before.sql
# Sem outra regra de INSERT em expenses, o passo 1 tem de parar sem mudar nada.
printf '%s\n' 'alter policy aberta on public.expenses to service_role;' > "$D/a.sql"
printf '%s\n' 'alter policy aberta on public.expenses to public;' > "$D/b.sql"
run "$D/a.sql"
if run migrations/20261230190000_couple_security_guards.sql; then echo "FALHOU: o passo 1 devia parar"; exit 1; fi
run "$D/b.sql"
run tests/before.sql
run migrations/20261230190000_couple_security_guards.sql
run tests/step1.sql
run migrations/20261230190100_couple_security_lockdown.sql
run tests/step2.sql
# Repetir o passo 1 depois do passo 2 não pode reabrir a RPC antiga.
run migrations/20261230190000_couple_security_guards.sql
run tests/step2.sql
run rollback/20261230190100_couple_security_lockdown.sql
run rollback/20261230190000_couple_security_guards.sql
# Voltar a aplicar depois de desfazer tem de funcionar.
run migrations/20261230190000_couple_security_guards.sql
run migrations/20261230190100_couple_security_lockdown.sql
run tests/step2.sql
echo "Todos os testes passaram."
