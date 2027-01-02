#!/usr/bin/env bash
# Testa quem pode alterar o plano, num Postgres local descartável. Nunca liga a nada
# remoto. O Postgres não corre como root: usar um utilizador normal.
# PG_BIN=/caminho/bin supabase/tests/plan-access/run.sh
set -euo pipefail
cd "$(dirname "$0")"
PG_BIN="${PG_BIN:-$(ls -d /usr/lib/postgresql/*/bin | tail -1)}"
M=../../migrations/20270101140000_plan_tables_read_only_for_clients.sql
D="$(mktemp -d)"
trap '"$PG_BIN/pg_ctl" -D "$D/data" stop -m immediate >/dev/null 2>&1 || true; rm -rf "$D"' EXIT
"$PG_BIN/initdb" -D "$D/data" -U supabase_admin -A trust -E UTF8 --locale=C >/dev/null
"$PG_BIN/pg_ctl" -D "$D/data" -o "-c listen_addresses='' -k $D" -l "$D/log" -w start >/dev/null
sql() { local u="$1"; shift; "$PG_BIN/psql" -X -q -At -h "$D" -U "$u" -d postgres -v ON_ERROR_STOP=1 "$@"; }
run() { sql "$1" -f "$2" 2>&1 >/dev/null | sed -E 's/^psql:[^ ]+ //; s/^NOTICE:  //'; }
acl() { sql postgres -c "select string_agg(relname || relacl::text, ' ' order by relname) from pg_class where oid in ('profiles'::regclass, 'subscriptions'::regclass)"; }
must_stop() { # motivo, estragar, repor
  sql postgres -c "$2"
  local antes; antes="$(acl)"
  if run postgres "$M" >/dev/null; then echo "FALHOU: a migration devia parar ($1)"; exit 1; fi
  [ "$antes" = "$(acl)" ] || { echo "FALHOU: mudou permissões apesar de parar ($1)"; exit 1; }
  sql postgres -c "$3"
  echo "ok  para sem mudar nada: $1"
}

run supabase_admin fixture.sql

# Os testes têm de falhar sem a migration, senão não provam nada.
if run supabase_admin cases.sql >/dev/null; then echo "FALHOU: os testes passam sem a migration"; exit 1; fi
echo "ok  os testes falham sem a migration"

must_stop "registo de contas sem permissões" "alter function handle_new_user() security invoker" "alter function handle_new_user() security definer"
must_stop "trial sem permissões" "alter function create_trial_on_signup() security invoker" "alter function create_trial_on_signup() security definer"
must_stop "RLS desligado" "alter table profiles disable row level security" "alter table profiles enable row level security"
must_stop "service role sem escrita" "revoke update on subscriptions from service_role" "grant update on subscriptions to service_role"

# Permissões em colunas soltas também têm de desaparecer.
sql postgres -c "grant update (is_beta) on profiles to authenticated"
run postgres "$M"
run supabase_admin cases.sql
# Repetir, agora como o SQL Editor: o ficheiro inteiro num só pedido.
sql postgres -c "$(cat "$M")"
run supabase_admin cases.sql >/dev/null
echo "ok  repetir a migration não muda o resultado"
echo "Todos os testes passaram."
