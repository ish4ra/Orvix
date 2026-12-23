#!/usr/bin/env bash
# Checks the daily quota of Orvix Managed AI Sinhala against a scratch
# PostgreSQL database (never a Supabase project). Everything runs in a
# transaction that is rolled back, so the database is left unchanged.
#
#   supabase/tests/ai_sinhala_quota/run.sh "postgresql://localhost:5432/scratch"
set -euo pipefail

if [ $# -ne 1 ]; then
  echo "usage: $0 <scratch database URL>" >&2
  exit 2
fi
database_url=$1
here=$(cd "$(dirname "$0")" && pwd)
migration="$here/../../migrations/20261223120000_ai_sinhala_v2_quota.sql"

{
  echo '\set ON_ERROR_STOP on'
  echo 'begin;'
  cat "$here/../account_deletion/auth_stub.sql"
  cat "$here/../security/supabase_defaults.sql"
  cat "$migration"
  # Applying it again must be harmless.
  cat "$migration"
  cat "$here/ai_sinhala_quota_test.sql"
  echo 'rollback;'
} | psql "$database_url" --no-psqlrc --quiet --tuples-only | sed '/^ *$/d'
