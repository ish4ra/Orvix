#!/usr/bin/env bash
# Writes the output of every Control Center function, run on fixture.sql,
# to supabase/functions/orvix-admin/fixtures/rpc.json. The Edge Function tests
# read this file, so the TypeScript layer is tested against what the
# database really returns. Re-run after changing a function or the fixture:
#
#   supabase/tests/control_center/export_fixtures.sh "postgresql://localhost:5432/scratch"
set -euo pipefail

if [ $# -ne 1 ]; then
  echo "usage: $0 <scratch database URL>" >&2
  exit 2
fi
database_url=$1
here=$(cd "$(dirname "$0")" && pwd)
migrations="$here/../../migrations"
out="$here/../../functions/orvix-admin/fixtures/rpc.json"
mkdir -p "$(dirname "$out")"

now="timestamptz '2026-10-21 12:00:00+00'"
calls=(
  # db_now is the real database clock; pin it so the fixture is stable.
  "health|public.orvix_cc_health($now) || jsonb_build_object('db_now', $now)"
  "activity|public.orvix_cc_activity($now)"
  "population_30|public.orvix_cc_population($now, 30)"
  "population_all|public.orvix_cc_population($now, null)"
  "versions|public.orvix_cc_versions($now)"
  "live|public.orvix_cc_live($now, 200)"
  "installations|public.orvix_cc_installations($now, '{}', 'last_seen', 50, 0)"
  "installation_i1|public.orvix_cc_installation($now, '00000000-0000-4000-8000-000000000001')"
  "account_links|public.orvix_cc_account_links($now)"
  "events_30|public.orvix_cc_events($now, 30)"
  "errors_30|public.orvix_cc_errors($now, 30, '{}', 100)"
  "error_4|public.orvix_cc_error($now, 4)"
)

pairs=""
for call in "${calls[@]}"; do
  name=${call%%|*}
  expression=${call#*|}
  if [ -n "$pairs" ]; then
    pairs+=", "
  fi
  pairs+="'$name', ($expression)"
done

{
  echo '\set ON_ERROR_STOP on'
  echo 'set client_min_messages = warning;'
  echo 'begin;'
  cat "$here/../account_deletion/auth_stub.sql"
  for migration in "$migrations"/*.sql; do cat "$migration"; done
  cat "$here/fixture.sql"
  echo "\\o $out"
  echo "select jsonb_pretty(jsonb_build_object($pairs));"
  echo '\o'
  echo 'rollback;'
} | psql "$database_url" --no-psqlrc --quiet --tuples-only --no-align >/dev/null

echo "wrote ${#calls[@]} fixtures to $out"
