#!/usr/bin/env bash
# Read-only pre-flight checks for deploying Control Center V2
# (docs/control-center/DEPLOY_RUNBOOK.md). Nothing here writes to the
# repository, to Supabase or to the website.
#
#   supabase/tests/control_center/preflight_check.sh              repository checks
#   supabase/tests/control_center/preflight_check.sh --offline    the same, without
#                                                                 the npm download
#   DATABASE_URL='postgresql://...' supabase/tests/control_center/preflight_check.sh
#                                   also runs read-only checks against that database
#
# Repository checks:
#   1. tools/vendor_supabase_js.sh --check: downloads the pinned npm tarball
#      into a temporary directory and compares it with the vendored copy
#   2. the index migration and the Control Center V2 migration
#   3. supabase/functions/orvix-admin/fixtures/rpc.json
#   4. the orvix-admin Edge Function files that a deploy bundles
#   5. the page in control-center/web/: CSP, SRI and vendored files
#
# Database checks run only when DATABASE_URL is set. The session is made
# read-only (SET SESSION CHARACTERISTICS AS TRANSACTION READ ONLY) and the
# statements run in a read-only transaction that is rolled back. They read catalog metadata and
# call orvix_cc_health() for its contract number only. They never read
# telemetry rows, credential payloads, function source or Vault secrets, and
# the database URL is never printed.
#
# Requires bash, python3 and, for the database checks, psql.
# Exit status: 0 when no check failed, 1 when one did, 2 for a usage error.
set -euo pipefail

offline=0
case "${1:-}" in
  "") ;;
  --offline) offline=1 ;;
  -h | --help)
    awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
    exit 0
    ;;
  *)
    echo "usage: $0 [--offline]" >&2
    exit 2
    ;;
esac
if [ $# -gt 1 ]; then
  echo "usage: $0 [--offline]" >&2
  exit 2
fi

root=$(cd "$(dirname "$0")/../../.." && pwd)
failures=0
# Check output is collected in a private temporary directory (never in the
# repository), so the failure count stays in this shell on any bash version.
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

emit() {
  # Prints one check line (PASS/FAIL/SKIP/INFO ...) and counts failures.
  printf '%s\n' "$1"
  case "$1" in
    FAIL*) failures=$((failures + 1)) ;;
  esac
}

report_file() {
  local line
  while IFS= read -r line || [ -n "$line" ]; do
    emit "$line"
  done <"$1"
}

echo "== 1. Vendored supabase-js"
if [ "$offline" = 1 ]; then
  emit "SKIP vendored supabase-js against the pinned npm tarball (--offline)"
else
  if vendor_output=$("$root/tools/vendor_supabase_js.sh" --check 2>&1); then
    emit "PASS vendored supabase-js matches the pinned npm tarball"
    vendor_sri=$(printf '%s\n' "$vendor_output" | sed -n 's/^script integrity for control-center\/web\/index.html: //p')
    if [ -n "$vendor_sri" ] && grep -qF "integrity=\"$vendor_sri\"" "$root/control-center/web/index.html"; then
      emit "PASS index.html pins the integrity value the tarball produces"
    else
      emit "FAIL index.html does not pin the integrity value printed by tools/vendor_supabase_js.sh"
    fi
  else
    emit "FAIL tools/vendor_supabase_js.sh --check failed:"
    printf '%s\n' "$vendor_output" | sed 's/^/     /'
  fi
fi

if ! python3 -I - "$root" >"$work/repository.txt" 2>&1 <<'PY'
import hashlib
import json
import re
import sys
from base64 import b64encode
from pathlib import Path

root = Path(sys.argv[1])


def ok(message):
    print(f"PASS {message}")


def bad(message):
    print(f"FAIL {message}")


def info(message):
    print(f"INFO {message}")


def check(condition, message, failure=None):
    if condition:
        ok(message)
    else:
        bad(failure or message)
    return condition


def read(path):
    return path.read_text(encoding="utf-8")


def strip_sql_comments(text):
    return "\n".join(line.split("--", 1)[0] for line in text.splitlines())


EXPECTED_FUNCTIONS = [
    "orvix_cc_platform", "orvix_cc_version_key", "orvix_cc_country",
    "orvix_cc_error_fingerprint", "orvix_cc_session_end", "orvix_cc_health",
    "orvix_cc_activity", "orvix_cc_population", "orvix_cc_versions",
    "orvix_cc_live", "orvix_cc_installations", "orvix_cc_installation",
    "orvix_cc_account_links", "orvix_cc_events", "orvix_cc_errors",
    "orvix_cc_error",
]

# --- 2. Migrations --------------------------------------------------------
print("== 2. Migrations")
migrations = root / "supabase" / "migrations"
index_sql = migrations / "20261021120000_analytics_dashboard_indexes.sql"
v2_sql = migrations / "20261203120000_control_center_v2_analytics.sql"
if check(index_sql.is_file(), f"{index_sql.name} exists"):
    body = strip_sql_comments(read(index_sql)).lower()
    check(
        re.search(r"create index if not exists orvix_analytics_sessions_started_idx\s+on public\.orvix_analytics_sessions", body) is not None,
        "the index migration creates orvix_analytics_sessions_started_idx with if not exists",
    )
    statements = [s.strip() for s in body.split(";") if s.strip()]
    check(len(statements) == 1, "the index migration has no other statement",
          f"the index migration has {len(statements)} statements, expected 1")

if check(v2_sql.is_file(), f"{v2_sql.name} exists"):
    raw = read(v2_sql)
    body = strip_sql_comments(raw)
    lower = body.lower()
    defined = re.findall(r"create or replace function public\.(orvix_cc_[a-z_]+)\s*\(", lower)
    missing = [name for name in EXPECTED_FUNCTIONS if name not in defined]
    extra = sorted(set(defined) - set(EXPECTED_FUNCTIONS))
    check(not missing and not extra and len(defined) == len(EXPECTED_FUNCTIONS),
          f"the V2 migration defines the {len(EXPECTED_FUNCTIONS)} expected orvix_cc_* functions",
          f"V2 functions differ from the expected list: missing {missing}, unexpected {extra}")
    check(lower.count("set search_path = ''") == len(defined),
          "every V2 function pins an empty search_path")
    check("security definer" not in lower, "no V2 function is SECURITY DEFINER")
    check(
        "revoke all on function %s from public, anon, authenticated" in lower
        and "grant execute on function %s to service_role" in lower,
        "the V2 grants revoke public, anon and authenticated and grant service_role only",
    )
    writes = re.findall(
        r"(?im)^\s*(insert\s+into|update\s+\S+\s+set|delete\s+from|truncate|alter\s+table|drop\s+|create\s+(?:table|policy|index|trigger|view|extension)|grant\s+\w+\s+on\s+(?:table|all\s+tables))",
        body,
    )
    check(not writes, "the V2 migration creates functions only (no table, policy, index or data change)",
          f"the V2 migration contains statements outside its read-only contract: {sorted(set(w.lower() for w in writes))}")
    contract = re.search(r"'contract',\s*(\d+)", body)
    health_ts = root / "supabase" / "functions" / "orvix-admin" / "domains" / "health.ts"
    expected = re.search(r"EXPECTED_CONTRACT\s*=\s*(\d+)", read(health_ts)) if health_ts.is_file() else None
    if contract and expected:
        check(contract.group(1) == expected.group(1),
              f"orvix_cc_health() reports database contract {contract.group(1)}, which domains/health.ts expects",
              f"orvix_cc_health() reports contract {contract.group(1)}, domains/health.ts expects {expected.group(1)}")
    else:
        bad("could not read the database contract from the migration and domains/health.ts")

# --- 3. Fixtures ----------------------------------------------------------
print("== 3. Edge Function fixtures")
fixtures = root / "supabase" / "functions" / "orvix-admin" / "fixtures"
rpc = fixtures / "rpc.json"
exporter = root / "supabase" / "tests" / "control_center" / "export_fixtures.sh"
try:
    data = json.loads(read(rpc))
except (OSError, ValueError) as error:
    bad(f"fixtures/rpc.json is not readable JSON ({type(error).__name__})")
    data = None
if data is not None:
    check(isinstance(data, dict), "fixtures/rpc.json is a JSON object")
    names = re.findall(r'"([a-z0-9_]+)\|public\.orvix_cc_', read(exporter)) if exporter.is_file() else []
    if isinstance(data, dict) and names:
        check(sorted(data) == sorted(names),
              f"fixtures/rpc.json has exactly the {len(names)} outputs export_fixtures.sh writes",
              f"fixtures/rpc.json keys {sorted(data)} differ from export_fixtures.sh {sorted(names)}")
        health = data.get("health")
        check(isinstance(health, dict) and health.get("contract") == 1,
              "the health fixture reports database contract 1")
    elif not names:
        bad("could not read the fixture names from export_fixtures.sh")
try:
    json.loads(read(fixtures / "github_releases.json"))
    ok("fixtures/github_releases.json is valid JSON")
except (OSError, ValueError) as error:
    bad(f"fixtures/github_releases.json is not readable JSON ({type(error).__name__})")

# --- 4. Edge Function -----------------------------------------------------
print("== 4. orvix-admin Edge Function")
function_dir = root / "supabase" / "functions" / "orvix-admin"
for rel in ["index.ts", "actions.ts", "http/handler.ts", "http/params.ts",
            "data/store.ts", "data/github.ts", "data/rpc_types.ts", "README.md"]:
    if not (function_dir / rel).is_file():
        bad(f"orvix-admin/{rel} is missing")
for rel in ["core", "domains"]:
    if not (function_dir / rel).is_dir():
        bad(f"orvix-admin/{rel}/ is missing")

IMPORT = re.compile(r"""(?:\bimport|\bexport)\s[^;]*?\bfrom\s*["']([^"']+)["']|\bimport\s*["']([^"']+)["']""", re.S)


def import_graph(entry):
    """The files a bundle of `entry` contains, and its non-relative imports."""
    seen, external, broken, queue = set(), set(), [], [entry]
    while queue:
        path = queue.pop()
        if path in seen:
            continue
        seen.add(path)
        for match in IMPORT.finditer(read(path)):
            spec = match.group(1) or match.group(2)
            if spec.startswith("."):
                target = (path.parent / spec).resolve()
                if target.is_file():
                    queue.append(target)
                else:
                    broken.append(f"{path.relative_to(root)} -> {spec}")
            else:
                external.add(spec)
    return seen, external, broken


entry = function_dir / "index.ts"
if entry.is_file():
    bundled, external, broken = import_graph(entry.resolve())
    check(not broken, f"every relative import of orvix-admin/index.ts resolves ({len(bundled)} files)",
          f"orvix-admin has unresolved imports: {broken}")
    tests = [p.name for p in bundled if p.name.endswith("_test.ts") or p.name.startswith("test_") or "fixtures" in p.parts]
    check(not tests, "the deployed import graph contains no test or fixture file",
          f"the deployed import graph includes test files: {sorted(tests)}")
    info("non-relative imports: " + ", ".join(sorted(external)))
    secret = re.compile(r"sb_secret_|service_role_key\s*[:=]\s*[\"']|eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}")
    leaks = [str(p.relative_to(root)) for p in bundled if secret.search(read(p))]
    check(not leaks, "no secret key or JWT literal in the deployed files",
          f"possible secret material in: {leaks}")

handler = function_dir / "http" / "handler.ts"
if handler.is_file():
    source = read(handler)
    gate, body = source.find("}, 403)"), source.find("await req.json()")
    check(gate != -1 and body != -1 and gate < body,
          "the handler answers 403 to non-owners before it parses the request body")
index_source = read(entry) if entry.is_file() else ""
check(re.search(r'ownerUserId\s*=\s*"[0-9a-f-]{36}"', index_source) is not None,
      "index.ts fixes a single owner user id")
check('Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")' in index_source,
      "index.ts reads the service role key from the function environment only")
actions = function_dir / "actions.ts"
if actions.is_file():
    api = re.search(r"export const CONTRACT\s*=\s*(\d+)", read(actions))
    check(api is not None and api.group(1) == "2", "the API response contract is 2",
          f"the API response contract is {api.group(1) if api else 'missing'}, the runbook expects 2")

# --- 5. Page --------------------------------------------------------------
print("== 5. Control Center page (control-center/web)")
web = root / "control-center" / "web"
html_path = web / "index.html"
if check(html_path.is_file(), "control-center/web/index.html exists"):
    html = read(html_path)
    csp_match = re.search(r'http-equiv="Content-Security-Policy" content="([^"]+)"', html)
    if check(csp_match is not None, "index.html declares a Content-Security-Policy"):
        directives = {}
        for part in csp_match.group(1).split(";"):
            words = part.split()
            if words:
                directives[words[0]] = words[1:]
        expected_csp = {
            "default-src": ["'none'"], "script-src": ["'self'"], "style-src": ["'self'"],
            "base-uri": ["'none'"], "form-action": ["'none'"],
        }
        wrong = {k: directives.get(k) for k, v in expected_csp.items() if directives.get(k) != v}
        check(not wrong, "CSP: default-src 'none', script-src and style-src 'self', base-uri and form-action 'none'",
              f"CSP directives differ: {wrong}")
        connect = directives.get("connect-src", [])
        check(len(connect) == 1 and re.fullmatch(r"https://[a-z0-9]{20}\.supabase\.co", connect[0]) is not None,
              "CSP: connect-src is a single Supabase project origin")
    scripts = re.findall(r"<script\b([^>]*)>", html)
    sources = [re.search(r'\bsrc="([^"]+)"', attrs) for attrs in scripts]
    check(all(s is not None for s in sources), "index.html has no inline script")
    remote = [s.group(1) for s in sources if s and re.match(r"(?i)(https?:)?//", s.group(1))]
    check(not remote, "every script loads from the page's own origin", f"remote scripts: {remote}")
    vendored = re.search(r'<script src="(vendor/supabase-js/[^"]+/supabase\.js)" integrity="(sha384-[^"]+)"', html)
    if check(vendored is not None, "the vendored supabase-js script carries an integrity value"):
        script = web / vendored.group(1)
        if script.is_file():
            actual = "sha384-" + b64encode(hashlib.sha384(script.read_bytes()).digest()).decode()
            check(actual == vendored.group(2), "the integrity value matches the vendored supabase.js",
                  "the integrity value does not match the vendored supabase.js")
            sums = script.parent / "SHA256SUMS"
            if sums.is_file():
                mismatched = []
                for line in read(sums).splitlines():
                    if not line.strip():
                        continue
                    digest, name = line.split(maxsplit=1)
                    target = script.parent / name.strip().lstrip("*")
                    if not target.is_file() or hashlib.sha256(target.read_bytes()).hexdigest() != digest:
                        mismatched.append(name.strip())
                check(not mismatched, "the vendored files match their SHA256SUMS",
                      f"vendored files differ from SHA256SUMS: {mismatched}")
            else:
                bad("the vendored supabase-js has no SHA256SUMS")
        else:
            bad(f"{vendored.group(1)} is missing")
    styles = re.findall(r'<link\b[^>]*rel="stylesheet"[^>]*href="([^"]+)"', html)
    check(styles and all(not re.match(r"(?i)(https?:)?//", s) and (web / s).is_file() for s in styles),
          "stylesheets load from the page's own origin and exist")

    app = web / "src" / "app.js"
    if check(app.is_file(), "control-center/web/src/app.js exists"):
        modules, external, broken = import_graph(app.resolve())
        check(not broken and not external, f"the page's modules import only existing sibling modules ({len(modules)} files)",
              f"page module problems: unresolved {broken}, non-relative {sorted(external)}")
        sinks = re.compile(r"\.innerHTML\b|\.outerHTML\b|insertAdjacentHTML|document\.write|\beval\s*\(|new Function\s*\(|\bimport\s*\(")
        flagged = [str(p.relative_to(root)) for p in modules if sinks.search(read(p))]
        check(not flagged, "the page's modules never parse HTML or run code from strings",
              f"HTML or code-from-string sinks in: {flagged}")
    secret = re.compile(r"sb_secret_|service_role|eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}")
    page_files = [html_path] + sorted((web / "src").rglob("*.js")) + sorted(web.glob("*.css"))
    leaks = [str(p.relative_to(root)) for p in page_files if p.is_file() and secret.search(read(p))]
    check(not leaks, "no secret key, service-role reference or JWT in the page", f"possible secret material in: {leaks}")
PY
then
  emit "FAIL the repository checks stopped with an error (output below)"
fi
report_file "$work/repository.txt"

if [ -n "${DATABASE_URL:-}" ]; then
  echo "== 6. Database (read-only)"
  if ! command -v psql >/dev/null 2>&1; then
    emit "FAIL DATABASE_URL is set but psql is not installed"
  else
    # Read-only for the whole session, plus an explicit read-only transaction
    # that is rolled back. Only SELECTs on catalog metadata and one call of
    # orvix_cc_health() (contract number only) run here. The settings are
    # made in SQL rather than PGOPTIONS so they also work through poolers.
    if psql "$DATABASE_URL" --no-psqlrc --quiet --tuples-only --no-align --field-separator='|' \
      -v ON_ERROR_STOP=1 >"$work/database.txt" 2>&1 <<'SQL'
set session characteristics as transaction read only;
begin transaction read only;
set local statement_timeout = '30s';
select 'read_only', current_setting('transaction_read_only');
select 'server_version', current_setting('server_version');
select 'sessions_table', coalesce(to_regclass('public.orvix_analytics_sessions')::text, 'missing');
select 'index_state', coalesce(
  (select case when i.indisvalid then 'valid' else 'invalid' end
     from pg_index i
    where i.indexrelid = to_regclass('public.orvix_analytics_sessions_started_idx')),
  'missing');
select 'sessions_size',
       case when c.reltuples < 0 then 'no row estimate yet (never analyzed)'
            else c.reltuples::bigint || ' rows (estimate)' end
       || ', ' || pg_size_pretty(pg_total_relation_size(c.oid))
  from pg_class c where c.oid = to_regclass('public.orvix_analytics_sessions');
select 'cc_functions', count(*)
  from pg_proc p
 where p.pronamespace = 'public'::regnamespace and p.proname like 'orvix\_cc\_%';
select 'cc_function_names', coalesce(string_agg(distinct p.proname::text, ',' order by p.proname::text), '')
  from pg_proc p
 where p.pronamespace = 'public'::regnamespace and p.proname like 'orvix\_cc\_%';
select count(*) = 3 as has_api_roles
  from pg_roles where rolname in ('anon', 'authenticated', 'service_role') \gset
\if :has_api_roles
select 'cc_client_executable', count(*)
  from pg_proc p
 cross join (values ('anon'), ('authenticated')) r(rolname)
 where p.pronamespace = 'public'::regnamespace and p.proname like 'orvix\_cc\_%'
   and has_function_privilege(r.rolname, p.oid, 'execute');
select 'cc_service_role_missing', count(*)
  from pg_proc p
 where p.pronamespace = 'public'::regnamespace and p.proname like 'orvix\_cc\_%'
   and not has_function_privilege('service_role', p.oid, 'execute');
\endif
select coalesce(bool_or(has_function_privilege(p.oid, 'execute')), false) as can_call_health
  from pg_proc p
 where p.pronamespace = 'public'::regnamespace and p.proname = 'orvix_cc_health'
   and pg_get_function_identity_arguments(p.oid) = 'p_now timestamp with time zone' \gset
\if :can_call_health
select 'cc_contract', public.orvix_cc_health(now()) ->> 'contract';
\endif
select 'credentials_table', case when to_regclass('public.orvix_user_credentials') is null
                                 then 'missing' else 'present' end;
select 'credentials_functions', count(*)
  from pg_proc p
 where p.pronamespace = 'public'::regnamespace
   and p.proname in ('load_orvix_credentials', 'save_orvix_credentials');
select exists (
  select 1 from pg_class c
   where c.oid = to_regclass('supabase_migrations.schema_migrations')
) as has_history \gset
\if :has_history
select 'history', coalesce(string_agg(version, ',' order by version), '')
  from supabase_migrations.schema_migrations
 where version in ('20261021120000', '20261203120000');
\endif
rollback;
SQL
    then
      if ! python3 -I - "$work/database.txt" >"$work/database_report.txt" 2>&1 <<'PY'
import sys

values = {}
for line in open(sys.argv[1], encoding="utf-8", errors="replace").read().splitlines():
    key, sep, value = line.partition("|")
    if sep:
        values[key.strip()] = value.strip()

expected = {
    "orvix_cc_platform", "orvix_cc_version_key", "orvix_cc_country",
    "orvix_cc_error_fingerprint", "orvix_cc_session_end", "orvix_cc_health",
    "orvix_cc_activity", "orvix_cc_population", "orvix_cc_versions",
    "orvix_cc_live", "orvix_cc_installations", "orvix_cc_installation",
    "orvix_cc_account_links", "orvix_cc_events", "orvix_cc_errors",
    "orvix_cc_error",
}

def say(kind, message):
    print(f"{kind} {message}")

say("PASS" if values.get("read_only") == "on" else "FAIL",
    "the session is read-only" if values.get("read_only") == "on" else "the session is not read-only")
say("INFO", f"PostgreSQL {values.get('server_version', 'unknown')}")

if values.get("sessions_table") == "missing":
    say("FAIL", "public.orvix_analytics_sessions does not exist: this is not the Orvix analytics database")
else:
    say("INFO", f"orvix_analytics_sessions: {values.get('sessions_size', 'unknown size')}")
    state = values.get("index_state")
    if state == "valid":
        say("PASS", "orvix_analytics_sessions_started_idx exists and is valid (20261021120000 applied)")
    elif state == "invalid":
        say("FAIL", "orvix_analytics_sessions_started_idx exists but is INVALID: drop it concurrently and rebuild (runbook, pre-flight)")
    else:
        say("FAIL", "orvix_analytics_sessions_started_idx is missing: apply 20261021120000 first (runbook, pre-flight)")

present = {n for n in values.get("cc_function_names", "").split(",") if n}
count = len(present)
if count == 0:
    say("INFO", "no orvix_cc_* function yet: the V2 migration is not applied (expected before deploy step 1)")
elif present == expected:
    say("INFO", f"all {len(expected)} orvix_cc_* functions exist: the V2 migration is applied")
else:
    say("FAIL", f"orvix_cc_* functions are incomplete: missing {sorted(expected - present)}, unexpected {sorted(present - expected)}")
if count:
    if "cc_client_executable" in values:
        exposed = values["cc_client_executable"]
        if exposed == "0":
            say("PASS", "anon and authenticated cannot execute any orvix_cc_* function")
        else:
            say("FAIL", f"anon or authenticated can execute orvix_cc_* functions ({exposed} grant(s)): re-apply the V2 migration's grants")
        missing_grants = values.get("cc_service_role_missing")
        if missing_grants == "0":
            say("PASS", "service_role can execute every orvix_cc_* function")
        else:
            say("FAIL", f"service_role cannot execute {missing_grants} orvix_cc_* function(s): re-apply the V2 migration's grants")
    else:
        say("FAIL", "the anon, authenticated and service_role roles are missing: this is not a Supabase database")
    contract = values.get("cc_contract")
    if contract is None:
        say("FAIL", "this database role cannot call orvix_cc_health(): connect as the project's postgres role")
    else:
        say("PASS" if contract == "1" else "FAIL",
            f"orvix_cc_health() reports database contract {contract} (expected 1)")

if values.get("credentials_table") == "present" and values.get("credentials_functions") == "2":
    say("INFO", "orvix_user_credentials and load/save_orvix_credentials exist (production-only objects): "
        "back up their definitions before deploying (runbook, pre-flight)")
else:
    say("INFO", "the production-only credential store was not found in this database")

if "history" in values:
    listed = {v for v in values["history"].split(",") if v}
    for version in ("20261021120000", "20261203120000"):
        state = "recorded as applied" if version in listed else "not recorded"
        say("INFO", f"migration history: {version} {state}")
else:
    say("INFO", "no supabase_migrations.schema_migrations table: migration history not available")
PY
      then
        emit "FAIL the database report stopped with an error (output below)"
      fi
      report_file "$work/database_report.txt"
    else
      emit "FAIL the read-only database checks could not run:"
      sed 's/^/     /' "$work/database.txt"
    fi
  fi
else
  echo "== 6. Database"
  echo "SKIP database checks (DATABASE_URL is not set)"
fi

echo
if [ "$failures" -eq 0 ]; then
  echo "preflight: no check failed"
  exit 0
fi
echo "preflight: $failures check(s) failed"
exit 1
