-- Follow-up to 20261026120000_add_missing_fk_indexes.sql.
-- Forward-only and idempotent. Verified read-only against the live DB
-- (project eiyyowygrovwuldjdano, ACTIVE_HEALTHY, Postgres 17.6).
--
-- 1) Covering indexes for the two remaining unindexed foreign keys on
--    public.capstone_submissions (course_id, module_id). The prior migration
--    did not cover this table; module_id is not served by the existing
--    (user_id, module_id, submitted_at) index because it is not the leading
--    column. Flagged by Supabase Performance Advisor: unindexed_foreign_keys.
-- 2) Wrap the remaining bare auth.uid() calls in the two policies still
--    flagged by auth_rls_initplan. (select auth.uid()) is semantically
--    identical to auth.uid(); it only lets the planner evaluate the call
--    once (initplan) instead of per row. Access is preserved exactly.
--    ALTER POLICY is naturally idempotent: re-running sets the same definition.
--
-- NOTE: plain CREATE INDEX IF NOT EXISTS (NOT CONCURRENTLY) keeps this file
-- transaction-safe and replayable. For a large/hot table, the live apply may
-- prefer CREATE INDEX CONCURRENTLY, which must run outside a transaction block.

CREATE INDEX IF NOT EXISTS idx_capstone_submissions_course_id ON public.capstone_submissions (course_id);
CREATE INDEX IF NOT EXISTS idx_capstone_submissions_module_id ON public.capstone_submissions (module_id);

ALTER POLICY "admins read custom plan requests"
  ON public.custom_plan_requests
  USING ( has_role( (select auth.uid()), 'admin'::app_role ) );

ALTER POLICY "admins read policy template requests"
  ON public.policy_template_requests
  USING ( has_role( (select auth.uid()), 'admin'::app_role ) );
