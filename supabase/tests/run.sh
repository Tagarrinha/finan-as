#!/usr/bin/env bash
# Testa as migrations num Postgres local descartável. Nunca liga a nada remoto.
# Corre tudo duas vezes: com as políticas de produção e com o pior caso.
# Servidor: PG_BIN=/caminho/bin supabase/tests/run.sh (a produção usa o Postgres 17).
set -euo pipefail
cd "$(dirname "$0")/.."
PG_BIN="${PG_BIN:-$(ls -d /usr/lib/postgresql/*/bin | tail -1)}"
PSQL="$(command -v "$PG_BIN/psql" || command -v psql)"
M1=migrations/20261230190000_couple_security_guards.sql
M2=migrations/20261230190100_couple_security_lockdown.sql

suite() {
  # politicas_finais: as que restam depois do rollback. allow_couple_expense_insert existe
  # no início (policies_*.sql), mas falta aqui de propósito: o passo 1 remove-a e o
  # rollback não a repõe.
  local mode="$1" D base=regra_base apagar=ok:1 politicas_finais=regra_base,regra_base,regra_base,regra_base,regra_base
  if [ "$mode" = production ]; then
    base=expenses_own apagar=ok:0
    politicas_finais=couple_expenses_members,couple_recurring_members,couples_members,expenses_own,recurring_own
  fi
  D="$(mktemp -d)"
  trap '"$PG_BIN/pg_ctl" -D "'"$D"'/data" stop -m immediate >/dev/null 2>&1 || true; rm -rf "'"$D"'"' EXIT
  "$PG_BIN/initdb" -D "$D/data" -U supabase_admin -A trust -E UTF8 --locale=C >/dev/null 2>&1
  "$PG_BIN/pg_ctl" -D "$D/data" -o "-c listen_addresses='' -k $D" -l "$D/log" -w start >/dev/null
  as() { # utilizador, resto dos argumentos do psql
    local user="$1"; shift
    "$PSQL" -X -q -t -h "$D" -U "$user" -d postgres -v ON_ERROR_STOP=1 -v apagar_convite="$apagar" -v politicas_finais="$politicas_finais" "$@" 2>&1 >/dev/null |
      sed -E "s/^psql:[^ ]+ //; s/^NOTICE:  //; /skipping$|converted to/d; s/^/[$mode] /"
  }
  run() { as postgres -f "$1"; }
  sql() { as postgres -c "$1"; }
  # O ficheiro tem de falhar e deixar o catálogo exatamente como estava.
  must_fail() {
    sql "delete from t_estado; insert into t_estado values ('antes', t_catalogo())"
    echo "[$mode] A seguir é esperado um ERROR: $2"
    if run "$1"; then echo "[$mode] FALHOU: devia parar ($2)"; return 1; fi
    sql "select t_eq('atómico: $2 não deixou restos', t_catalogo(), (select valor from t_estado))"
  }
  as supabase_admin -f tests/fixture_admin.sql
  run tests/fixture.sql
  run "tests/policies_$mode.sql"
  sql "select t_eq('servidor $("$PG_BIN/postgres" --version | grep -oE '[0-9]+\.[0-9]+' | head -1), postgres sem superutilizador', (select rolsuper::text from pg_roles where rolname = current_user), 'false')"
  sql "select t_eq('antes: allow_couple_expense_insert existe', (select count(*)::text from pg_policies where policyname = 'allow_couple_expense_insert'), '1')"
  run tests/before.sql
  run "tests/before_$mode.sql"

  must_fail "$M2" "passo 2 antes do passo 1"
  sql "alter policy $base on public.expenses to service_role"
  must_fail "$M1" "sem outra regra de INSERT"
  sql "alter policy $base on public.expenses to public"
  sql "alter function insert_couple_expense rename to outro_nome"
  must_fail "$M1" "falha no último bloco"
  sql "alter function outro_nome rename to insert_couple_expense"

  run "$M1"
  sql "select t_eq('passo 1: allow_couple_expense_insert removida', (select count(*)::text from pg_policies where policyname = 'allow_couple_expense_insert'), '0')"
  run tests/step1.sql
  run tests/couple_account.sql
  run tests/isolation.sql
  run "$M2"
  run tests/step2.sql
  run tests/isolation.sql

  # Dez pedidos ao mesmo tempo para a mesma despesa: uma cópia por pessoa.
  local pids=() i
  for i in 1 2 3 4 5 6 7 8 9 10; do sql "select t_eq('simultâneo $i', t_as('a', 'select sync_couple_expense(1)'), 'ok:1')" & pids+=($!); done
  for i in "${pids[@]}"; do wait "$i"; done
  sql "select t_eq('simultâneo: uma cópia por pessoa', (select count(*) || '/' || count(distinct user_id) from expenses where couple_expense_id = 1), '2/2')"

  # Dez aceitações do mesmo convite ao mesmo tempo: um casal e uma conta.
  sql "insert into couples (id, user1_id, user1_email, user2_email) values (50, u('c'), 'c@t', '8@t')"
  pids=()
  for i in 1 2 3 4 5 6 7 8 9 10; do sql "select t_eq('aceitar ao mesmo tempo $i', t_as('8', format('update couples set user2_id = %L, status = ''active'' where id = 50', u('8'))), 'ok:1')" & pids+=($!); done
  for i in "${pids[@]}"; do wait "$i"; done
  sql "select t_eq('aceitar ao mesmo tempo: um casal ativo e uma conta', (select status || ' ' || (select count(*) from couple_account where couple_id = 50) from couples where id = 50), 'active 1')"
  sql "delete from couples where id = 50"

  # Repetir o passo 1 depois do passo 2 não pode reabrir a RPC antiga.
  run "$M1"
  run tests/step2.sql
  run "rollback/${M2#*/}"
  run "rollback/${M1#*/}"
  run tests/after_rollback.sql
  # Voltar a aplicar, agora como o SQL Editor: o ficheiro inteiro num só pedido.
  sql "$(cat "$M1")"
  sql "$(cat "$M2")"
  run tests/step2.sql
  run tests/isolation.sql
  echo "[$mode] Todos os testes passaram."
}

L="$(mktemp -d)"
(set -e; suite production) > "$L/1" & p1=$!
(set -e; suite worst) > "$L/2" & p2=$!
r=0; wait $p1 || r=1; wait $p2 || r=1
cat "$L/1" "$L/2"; rm -rf "$L"
exit $r
