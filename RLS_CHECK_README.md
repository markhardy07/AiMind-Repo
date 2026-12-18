# Row Level Security (RLS) Check Setup

This repository includes an automated Row Level Security check that ensures every
public base table in the Supabase database has RLS enabled.

## How it works

A single GitHub Actions workflow connects **directly to Postgres** with `psql`
(using the `SUPABASE_DB_*` secrets) and runs a read-only query against the
system catalogs. It fails the build if any base table in the `public` schema has
RLS disabled, and prints a warning (without failing) for tables that have RLS
enabled but no policies defined.

> **Why not the Supabase REST API?** Earlier versions called a
> `public.exec_sql(query)` RPC through the Supabase REST API. That function does
> not exist in the project, so every run failed with
> `PGRST202 — Could not find the function public.exec_sql(query) in the schema cache`.
> The check now queries Postgres directly and needs no custom RPC.

## Files

- `.github/workflows/rls-check.yml` — the GitHub Actions workflow (one job)
- `scripts/check-rls.sh` — the check script the workflow runs (also usable locally)

> **Consolidation note:** this check previously shipped as four near-duplicate
> workflows (`rls-check.yml`, `rls-check-simple.yml`, `rls-check-api-keys.yml`,
> `rls-check-supabase-cli.yml`) plus extra standalone scripts
> (`rls-check-focused.sh`, `rls-check-focused.ps1`). They all verified the same
> thing through different connection methods; two of them relied on the missing
> `exec_sql` RPC. They have been collapsed into the single workflow + script
> above.

## GitHub Actions Setup

### 1. Configure GitHub Secrets

Add the following secrets to your GitHub repository
(**Settings → Secrets and variables → Actions → New repository secret**):

```
SUPABASE_DB_HOST=your-supabase-project-ref.supabase.co
SUPABASE_DB_PORT=5432
SUPABASE_DB_NAME=postgres
SUPABASE_DB_USER=postgres
SUPABASE_DB_PASSWORD=your-supabase-db-password
```

**To find your Supabase connection details:**
1. Go to your Supabase project dashboard
2. Click **Settings** → **Database**
3. Scroll down to **Connection parameters** / **Connection string**

### 2. Database User Requirements

The database user only needs read access to the system catalogs:

```sql
GRANT USAGE ON SCHEMA public TO your_user;
-- Reads from pg_class, pg_namespace, pg_policy (all readable by default roles)
```

## Local Testing

```bash
chmod +x scripts/check-rls.sh

PGHOST=your-host.supabase.co \
PGPORT=5432 \
PGDATABASE=postgres \
PGUSER=postgres \
PGPASSWORD=your-password \
./scripts/check-rls.sh
```

## What the Check Does

1. ✅ **Passes** if every public base table has RLS enabled
2. ❌ **Fails** (exit 1) if any public base table is missing RLS
3. ⚠️ **Warns** (does not fail) for tables with RLS enabled but no policies

**Example output when passing:**
```
🔍 RLS Security Check
📡 Target: postgres@db.xxxx.supabase.co:5432/postgres
==================================================

✅ All public base tables have Row Level Security enabled.
```

**Example output when failing:**
```
🔍 RLS Security Check
📡 Target: postgres@db.xxxx.supabase.co:5432/postgres
==================================================

❌ Tables WITHOUT Row Level Security:
   - public.users
   - public.posts

🚨 SECURITY ALERT: 2 public table(s) found without RLS enabled!
```

## Fixing RLS Issues

If the check fails, enable RLS on the affected tables:

```sql
-- Enable RLS on a table
ALTER TABLE table_name ENABLE ROW LEVEL SECURITY;

-- Add a basic policy (example)
CREATE POLICY "Enable read access for authenticated users"
ON table_name FOR SELECT
TO authenticated
USING (true);
```

## Workflow Triggers

The check runs on:
- Push to `main`, `master`, or `develop` branches
- Pull requests targeting `main`, `master`, or `develop` branches

## Security Notes

- The check is strictly **read-only**: it issues `SELECT` statements against the
  Postgres system catalogs and pins the session to
  `default_transaction_read_only = on`, so it can never mutate the database
- No application data is accessed or logged
- Connection details are stored securely in GitHub Secrets
- System catalogs used: `pg_class`, `pg_namespace`, `pg_policy`
