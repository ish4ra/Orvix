#!/usr/bin/env bash
# Checks 20261224120000_credential_store_keeps_every_name.sql against a scratch
# PostgreSQL database (never a Supabase project): on a project without a
# credential store, and on top of every kind of store production could have,
# since that one is not in the repository. Each must keep what users had, then
# pass migration_test.sql and the whole contract, and going back must work.
# Everything runs in transactions that are rolled back.
#
#   supabase/tests/credentials_contract/migration.sh "postgresql://localhost:5432/scratch"
set -euo pipefail

if [ $# -ne 1 ]; then
  echo "usage: $0 <scratch database URL>" >&2
  exit 2
fi
database_url=$1
cd "$(dirname "$0")"
name=20261224120000_credential_store_keeps_every_name.sql

for store in none replacing merging filtering rejecting invoker; do
  echo "== earlier store: $store"
  {
    echo '\set ON_ERROR_STOP on'
    echo 'set client_min_messages = warning;'
    echo 'begin;'
    echo "select set_config('test.earlier_store', '$store', true);"
    cat ../account_deletion/auth_stub.sql ../security/supabase_defaults.sql
    case $store in
      none) ;;
      replacing | invoker) cat "doubles/$store.sql" ;;
      *) cat doubles/replacing.sql "doubles/$store.sql" ;;
    esac
    cat before_migration.sql "../../migrations/$name" migration_test.sql
    echo 'savepoint migrated;'
    cat contract_test.sql
    if [ "$store" != none ]; then
      echo 'rollback to savepoint migrated;'
      cat "../../rollback/$name" rollback_test.sql
    fi
    echo 'rollback;'
  } | psql "$database_url" --no-psqlrc --quiet --tuples-only | sed '/^ *$/d' |
    grep -v '^ *PASS '
done
