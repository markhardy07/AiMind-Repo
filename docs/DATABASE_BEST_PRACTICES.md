# Database Best Practices & Supabase Cleanup Plan

Prioritized hardening and cleanup plan for the AiMindSync Supabase/Postgres database. Overall database health is good; the items below are incremental improvements surfaced by the Supabase Performance and Security advisors.

## Tier-1 — APPLIED to production (2026-12-18)

The Tier-1 (safe, high-value) fixes have been **applied to the live database** on 2026-12-18. Migration recorded live as `20261218193641` (repo file `20261218193000_...`):

- **2 `capstone_submissions` FK covering indexes** (`course_id`, `module_id`).
- **2 RLS `auth.uid()` policy wraps** — the flagged policies now use `(select auth.uid())` so the planner evaluates the call once per statement instead of once per row.

Advisor result after apply: **`unindexed_foreign_keys` and `auth_rls_initplan` both cleared.**

## Remaining items — status (staged, NOT applied to prod)

The remaining best-practice changes are staged as **reviewed, version-controlled SQL under `docs/sql/`** and have **not** been applied to production. Each must be reviewed/tested first.

| Item | Script / location | Risk | Decision / action still needed |
| --- | --- | --- | --- |
| Drop 7 empty, unreferenced tables | `docs/sql/drop_empty_unreferenced_tables.sql` | **Destructive** | Confirm none is a pending (not-yet-shipped) feature before applying. `course_media` was **excluded** (referenced by `get_module_manifest`). |
| Revoke EXECUTE on admin/internal SECURITY DEFINER funcs | `docs/sql/revoke_security_definer_execute.sql` | Defense-in-depth | Verify no admin-frontend call path (admins are `authenticated`) before revoking from `authenticated`; 5 admin funcs + `claim_orphaned_seat_pools` (anon-only). |
| Consolidate ~11 multiple-permissive-policy groups | `docs/sql/consolidate_permissive_policies.sql` | **Write-access risk** | **Recommend defer.** 2 safe SELECT merges; 8 require splitting a `FOR ALL` admin policy; `processed_events` leave as-is. Test every command as anon/user/admin. |
| Move `vector` extension `public` → `extensions` | `docs/sql/move_vector_to_extensions.sql` | **RAG risk** | Test embeddings (`match_module_chunks`) in a branch/staging first; previously deferred to the January baseline (`security/ignored-findings.json`). |
| Harden function `search_path` | `docs/sql/harden_function_search_path.sql` | Low | Run the diagnostic, review emitted `ALTER FUNCTION ... SET search_path=''`, then apply. |
| RLS `auth.*()` wraps (remaining ~68 beyond Tier-1) | `docs/sql/rls_wrap_auth_calls.sql` | Low | Run the diagnostic, review, apply the emitted `ALTER POLICY` statements. |
| Auth & platform hardening (dashboard-only) | Supabase Dashboard — no migration | Mixed | Owner (Mark): leaked-password protection (HIGH), MFA, OTP/email-link expiry, SSL enforcement, PITR/backups, network restrictions, percentage-based connection pooling. |
| ~51 unused indexes | advisor `unused_index` | Low | **Revisit in ~60–90 days** after more production traffic; drop only confirmed-redundant ones individually — do **not** bulk-drop. |

## Shipped in this change set

Migrations (forward-only, idempotent):

- `supabase/migrations/20261026120000_add_missing_fk_indexes.sql` — adds 8 covering indexes for foreign keys that the Performance Advisor flagged as unindexed (`mentor_requests.course_id`/`module_id`, `scholarship_redemptions.user_id`, `scholarship_seats.created_by`, `social_link_clicks.post_id`, `social_posts.created_by`/`short_link_id`, `social_short_links.created_by`).
- `supabase/migrations/20261026120100_add_rate_limit_primary_keys.sql` — adds surrogate `id bigint GENERATED ALWAYS AS IDENTITY` primary keys to the two rate-limit scratch tables that lack one (`recaptcha_rate_limit`, `lilt_zoom_link_rate_limit`). Identity backfills existing rows, and inserts that omit `id` keep working.

Review-and-run SQL scripts in `docs/sql/` — these **PRINT** statements for an operator to review and run manually against the live DB; **nothing is auto-applied**:

- `docs/sql/rls_wrap_auth_calls.sql` — emits `ALTER POLICY` statements wrapping bare `auth.*()` calls in RLS policies as `(select auth.*())` (fixes the `auth_rls_initplan` advisory); skips calls that are already wrapped.
- `docs/sql/rls_consolidate_permissive_policies.sql` — finds tables with multiple permissive policies for the same role+action and prints a logic-preserving merge template (OR the conditions into one policy).
- `docs/sql/harden_function_search_path.sql` — emits `ALTER FUNCTION ... SET search_path = ''` for `public` functions that do not already pin a search_path (fixes `function_search_path_mutable`).

## Priority order

1. **Confirm the 4 RLS-no-policy tables behave as intended.** Tables with RLS enabled but no policy deny all access by default; verify that is intended for: `growth_metrics_weekly`, `mailerlite_event_ledger`, `marketing_signup_rate_limit`, `module_transcript_chunks`.
2. **Audit privileged SECURITY DEFINER functions:** `grant_admin_user_sd`, `perform_admin_action`, `admin_insert_enrollment`, `deactivate_user`, `claim_orphaned_seat_pools`, `ensure_enrollment_for_entitlement`. A prior review found these already guarded with `has_role(..., 'admin')` and with `EXECUTE` revoked from `anon`/`PUBLIC` — re-confirm on each change.
3. **FK indexes** — *done, this change set.*
4. **RLS policy rewrites:** wrap 68 per-row `auth.*()` calls and consolidate 18 duplicate-permissive policy pairs. Use the `docs/sql/rls_wrap_auth_calls.sql` and `docs/sql/rls_consolidate_permissive_policies.sql` scripts.
5. **Harden function `search_path`** using `docs/sql/harden_function_search_path.sql`.
6. **Rate-limit primary keys** — *done, this change set.*
7. **Classify & drop clutter tables** — classify before dropping (see "Deferred by decision").
8. **Review ~40 unused indexes later** — investigate individually; **do not bulk-drop** (an index can be unused simply because the feature using it is not live yet).

## Dashboard-only settings (operator must change; cannot be a migration)

These live in the Supabase dashboard and have no SQL migration equivalent:

- Switch Auth to **percentage-based connections** (pooler/connection settings).
- Enable **leaked-password protection** (HaveIBeenPwned integration).
- Review **OTP / email-link expiry** windows and available **MFA** options.

## Deferred by decision

- **Move the `vector` extension** from the `public` schema into a dedicated `extensions` schema — deferred to the January baseline; recorded in `security/ignored-findings.json`.
- **Do not bulk-drop the ~40 unused indexes** — review each individually first.
- **Classify clutter tables before dropping** — `function_backups`, `policy_backups`, `uat_discussions`, `smoke_test_runs`, and the empty scaffolding tables need to be classified as *pending-feature* vs *dead* before any drop.

## Operator steps that remain

- **Apply the migrations to the live DB out-of-band.** CI does **not** apply migrations — run `supabase db push` (or the team's usual deploy process).
- **Run the 3 `docs/sql/` scripts in the Supabase SQL editor** and review their printed output before executing any of the generated statements.
- **Make the dashboard settings changes** listed above (percentage-based connections, leaked-password protection, OTP/MFA review).

## Remaining best-practices backlog — 2026-12-18 review

Grouped by who acts and where, because most of what remains is **not** a code migration. Nothing in this backlog has been applied to the live database or opened as a PR yet.

### Group A — Auth & platform hardening (Supabase Dashboard; owner: Mark; no migration possible)

Standard Supabase Security/Auth-advisor items that a SQL/migration review cannot catch or fix:

- **Leaked-password protection (HaveIBeenPwned)** — enable in Authentication → Password settings; rejects known-breached passwords; off by default. **Priority: HIGH** (cheap, pure security win). *(already tracked above under "Dashboard-only settings"; called out here as the highest-value dashboard item.)*
- **MFA options** — review enabled factors (TOTP at minimum) under Authentication. **Priority: medium.** *(already tracked above.)*
- **OTP / email-link expiry** — Supabase recommends email OTP expiry under 1 hour; the default is often longer. Set under Authentication → Email. **Priority: medium.** *(already tracked above.)*
- **SSL enforcement on database connections** — Settings → Database → "Enforce SSL on incoming connections". **Priority: medium.**
- **Point-in-time recovery (PITR) / backup retention** — confirm retention matches a production revenue system's needs. **Priority: medium** (plan-dependent).
- **Network restrictions** — if no third party needs direct Postgres access, restrict allowed IPs. **Priority: low.**
- **Connection pooling = percentage-based** — switch from an absolute 10 connections so it scales (from the original audit). **Priority: low.** *(already tracked above.)*

### Group B — Live-DB SQL (owner: a session with Supabase SQL editor / MCP; generated, not yet applied)

These scripts already exist in `docs/sql/` and apply nothing on their own — run each against the live DB, review the emitted statements, then apply. *(All three are already tracked above under "Shipped in this change set" and "Priority order"; listed here for backlog completeness.)*

- `rls_wrap_auth_calls.sql` — wrap the ~68 per-row `auth.*()` RLS-initplan warnings.
- `rls_consolidate_permissive_policies.sql` — consolidate the ~18 duplicate permissive SELECT policies.
- `harden_function_search_path.sql` — set `search_path = ''` on SECURITY DEFINER / public functions that lack it (a Security-advisor warning not called out in the original audit).

### Group C — Confirm-then-act (investigation, low risk)

- Confirm the 4 RLS-enabled, no-policy tables (`growth_metrics_weekly`, `mailerlite_event_ledger`, `marketing_signup_rate_limit`, `module_transcript_chunks`) are intentionally service-role-only and not silently breaking a client read. *(already tracked above under "Priority order" #1.)*
- Check `pg_views` / catalogs for any **SECURITY DEFINER views** that bypass RLS (Supabase flags these; not in the original audit, and distinct from the SECURITY DEFINER *function* audit already tracked above).
- Classify clutter tables before dropping (`function_backups`, `policy_backups`, `uat_discussions`, `smoke_test_runs`, and empty scaffolding): "pending feature" vs "dead". *(already tracked above under "Deferred by decision".)*
- Unused indexes (~40): revisit after more production traffic; drop only confirmed-redundant ones. *(already tracked above.)*

### Group D — Deferred by decision

- Move the `vector` extension from `public` → `extensions` (recorded in `security/ignored-findings.json`; deferred to the January baseline). *(already tracked above under "Deferred by decision".)*

### Genuinely new vs the original audit

Items that are **new beyond the original audit**: **leaked-password protection**, **MFA**, **OTP expiry**, **SSL enforcement**, **PITR / backups**, **network restrictions**, the **SECURITY DEFINER-views check**, and framing **function `search_path` hardening** as a Security-advisor item. (The first three are already carried in this doc's "Dashboard-only settings" section above as dashboard follow-ups.) Everything else in this backlog consolidates or confirms prior findings.
