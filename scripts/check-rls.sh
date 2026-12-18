#!/usr/bin/env bash
#
# RLS Security Check
# =================
# Fails (exit 1) if any base table in the `public` schema has Row Level
# Security DISABLED. Warns (does not fail) on tables that have RLS enabled
# but no policies defined.
#
# How it connects
# ---------------
# Uses `psql` with the standard libpq environment variables. In CI these are
# populated from the repository's SUPABASE_DB_* GitHub secrets:
#   PGHOST     <- SUPABASE_DB_HOST
#   PGPORT     <- SUPABASE_DB_PORT      (default 5432)
#   PGDATABASE <- SUPABASE_DB_NAME      (default postgres)
#   PGUSER     <- SUPABASE_DB_USER      (default postgres)
#   PGPASSWORD <- SUPABASE_DB_PASSWORD  (required)
#
# This check does NOT depend on any `exec_sql` RPC (the old curl-based
# workflows failed with PGRST202 because that function does not exist in the
# Supabase project). It talks to Postgres directly and queries the system
# catalogs.
#
# Read-only guarantee
# -------------------
# Every statement is a SELECT against the Postgres system catalogs, and the
# session is pinned to `default_transaction_read_only = on`, so the check can
# never mutate the database.
#
# Usage:
#   PGPASSWORD=... ./scripts/check-rls.sh
#   PGHOST=host PGUSER=user PGPASSWORD=pass ./scripts/check-rls.sh

set -euo pipefail

export PGHOST=${PGHOST:-localhost}
export PGPORT=${PGPORT:-5432}
export PGDATABASE=${PGDATABASE:-postgres}
export PGUSER=${PGUSER:-postgres}

if [ -z "${PGPASSWORD:-}" ]; then
  echo "❌ Error: PGPASSWORD is not set (expected from the SUPABASE_DB_PASSWORD secret)."
  echo "Usage: PGPASSWORD=your_password ./scripts/check-rls.sh"
  exit 1
fi

# Run a read-only SELECT and return its rows (pipe-free, one value per line).
# The leading SET pins the session to read-only so the query can never mutate.
run_query() {
  psql --no-psqlrc -X -q -t -A \
    -v ON_ERROR_STOP=1 \
    -c "SET default_transaction_read_only = on;" \
    -c "$1"
}

echo "🔍 RLS Security Check"
echo "📡 Target: ${PGUSER}@${PGHOST}:${PGPORT}/${PGDATABASE}"
echo "=================================================="

# Verify connectivity with a trivial read-only query before the real checks.
if ! run_query "SELECT 1;" > /dev/null 2>&1; then
  echo "❌ Error: cannot connect to the database."
  echo "   Check the SUPABASE_DB_* secrets (host/port/name/user/password)."
  exit 1
fi

# --- Check 1: base tables in `public` with RLS disabled (hard failure) -------
TABLES_WITHOUT_RLS=$(run_query "
SELECT n.nspname || '.' || c.relname
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relkind = 'r'            -- ordinary base tables only
  AND c.relrowsecurity = false
ORDER BY 1;")

# --- Check 2: tables with RLS enabled but NO policies (warning only) ---------
TABLES_RLS_NO_POLICY=$(run_query "
SELECT n.nspname || '.' || c.relname
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relkind = 'r'
  AND c.relrowsecurity = true
  AND NOT EXISTS (SELECT 1 FROM pg_policy p WHERE p.polrelid = c.oid)
ORDER BY 1;")

if [ -n "${TABLES_RLS_NO_POLICY//[[:space:]]/}" ]; then
  echo ""
  echo "⚠️  WARNING: public tables with RLS enabled but NO policies defined"
  echo "   (RLS with zero policies denies all access via the anon/auth roles):"
  echo "$TABLES_RLS_NO_POLICY" | sed 's/^/   - /'
fi

if [ -n "${TABLES_WITHOUT_RLS//[[:space:]]/}" ]; then
  COUNT=$(printf '%s\n' "$TABLES_WITHOUT_RLS" | grep -c . || true)
  echo ""
  echo "❌ Tables WITHOUT Row Level Security:"
  echo "$TABLES_WITHOUT_RLS" | sed 's/^/   - /'
  echo ""
  echo "🚨 SECURITY ALERT: ${COUNT} public table(s) found without RLS enabled!"
  echo ""
  echo "To enable RLS on a table, run:"
  echo "  ALTER TABLE <table_name> ENABLE ROW LEVEL SECURITY;"
  echo "Then add appropriate policies, e.g.:"
  echo "  CREATE POLICY <policy_name> ON <table_name> FOR SELECT TO authenticated USING (true);"
  exit 1
fi

echo ""
echo "✅ All public base tables have Row Level Security enabled."
exit 0
