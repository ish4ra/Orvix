#!/usr/bin/env bash
# Checks the Control Center V2 analytics functions
# (supabase/migrations/20261203120000_control_center_v2_analytics.sql)
# against a known fixture in a scratch PostgreSQL database (never a Supabase
# project). Every metric below has a hand-computed expected value; see the
# comments in control_center_test.sql. Everything runs in a transaction that
# is rolled back.
#
#   supabase/tests/control_center/run.sh "postgresql://localhost:5432/scratch"
set -euo pipefail

if [ $# -ne 1 ]; then
  echo "usage: $0 <scratch database URL>" >&2
  exit 2
fi
database_url=$1
here=$(cd "$(dirname "$0")" && pwd)
migrations="$here/../../migrations"

{
  echo '\set ON_ERROR_STOP on'
  echo 'begin;'
  cat "$here/../account_deletion/auth_stub.sql"
  for migration in "$migrations"/*.sql; do
    cat "$migration"
  done
  # Applying the Control Center migration again must be harmless.
  cat "$migrations/20261203120000_control_center_v2_analytics.sql"
  cat "$here/fixture.sql"
  cat "$here/control_center_test.sql"
  echo 'rollback;'
} | psql "$database_url" --no-psqlrc --quiet --tuples-only
