-- =============================================================================
-- drop_empty_unreferenced_tables.sql  —  STAGED, forward-only cleanup (NOT applied)
-- =============================================================================
-- Status
--   NOT YET APPLIED. This script is version-controlled for human review. Review,
--   test on a branch/staging, and confirm the caveat below BEFORE running any of
--   it against production. CI does not apply it.
--
-- Purpose
--   Drop empty, unreferenced "scaffolding" tables flagged as cleanup candidates.
--   Each DROP is forward-only (idempotent via IF EXISTS) and plain (no CASCADE):
--   a plain DROP TABLE removes the table's own indexes, triggers and RLS policies
--   but will ERROR rather than silently cascade if any object still depends on the
--   table — a deliberate safety net.
--
-- RISK: DESTRUCTIVE.
--   Confirm each table is NOT a pending (not-yet-shipped) feature before applying —
--   application code is not visible to this analysis. Dropping a planned-feature
--   table will break unreleased code. The read-only checks below prove only that
--   the LIVE database does not reference these tables; they cannot prove the
--   frontend / edge functions / pending branches do not expect them.
--
-- Read-only evidence gathered 2026-12-18 against project eiyyowygrovwuldjdano
--   For each candidate: exact row count (count(*)), incoming FK references
--   (pg_constraint contype='f', confrelid = table), and name references from
--   views (pg_views.definition), functions (pg_proc.prosrc) and triggers
--   (pg_trigger). Table-owned updated_at triggers are noted but are NOT blockers
--   (they are dropped automatically with the table).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- EXCLUDED — do NOT drop (referenced; failed the read-only safety check)
-- -----------------------------------------------------------------------------
--   public.course_media
--     rows: 0, incoming FK: none.
--     BLOCKER: referenced by name in SECURITY DEFINER function
--       public.get_module_manifest(p_course_code text, p_language text)
--       (it SELECTs cm.language/bucket/object_key/duration_sec FROM public.course_media).
--     Also carries a multiple-permissive-policy pair (see
--     consolidate_permissive_policies.sql) and trigger trg_course_media_updated_at.
--     Dropping it would break get_module_manifest (a live client RPC). EXCLUDED.
-- -----------------------------------------------------------------------------


-- -----------------------------------------------------------------------------
-- 1. public.brand_assets
--    rows: 0 | incoming FK: none | views: none | functions: none | triggers: none
-- -----------------------------------------------------------------------------
DROP TABLE IF EXISTS public.brand_assets;

-- -----------------------------------------------------------------------------
-- 2. public.course_slides
--    rows: 0 | incoming FK: none | views: none | functions: none
--    triggers: update_course_slides_updated_at (table-owned; drops with the table)
-- -----------------------------------------------------------------------------
DROP TABLE IF EXISTS public.course_slides;

-- -----------------------------------------------------------------------------
-- 3. public.course_variants
--    rows: 0 | incoming FK: none | views: none | functions: none
--    triggers: update_course_variants_updated_at (table-owned; drops with the table)
--    note: unused index idx_course_variants_coursebox_id drops with the table
-- -----------------------------------------------------------------------------
DROP TABLE IF EXISTS public.course_variants;

-- -----------------------------------------------------------------------------
-- 4. public.org_partners
--    rows: 0 | incoming FK: none | views: none | functions: none
--    triggers: set_org_partners_updated_at (table-owned; drops with the table)
-- -----------------------------------------------------------------------------
DROP TABLE IF EXISTS public.org_partners;

-- -----------------------------------------------------------------------------
-- 5. public.nonprofit_verifications
--    rows: 0 | incoming FK: none | views: none | functions: none | triggers: none
--    note: unused indexes nonprofit_verifications_pool_idx /
--          nonprofit_verifications_status_idx drop with the table
-- -----------------------------------------------------------------------------
DROP TABLE IF EXISTS public.nonprofit_verifications;

-- -----------------------------------------------------------------------------
-- 6. public.video_integrity_reports
--    rows: 0 | incoming FK: none | views: none | functions: none | triggers: none
--    note: unused index idx_video_integrity_reports_started_at drops with the table
-- -----------------------------------------------------------------------------
DROP TABLE IF EXISTS public.video_integrity_reports;

-- -----------------------------------------------------------------------------
-- 7. public.sent_assessment_emails
--    rows: 0 | incoming FK: none | views: none | functions: none | triggers: none
-- -----------------------------------------------------------------------------
DROP TABLE IF EXISTS public.sent_assessment_emails;

-- =============================================================================
-- Summary: 7 tables staged to drop; 1 (course_media) EXCLUDED because
-- get_module_manifest() references it. All 7 are empty with no incoming FK and
-- no view/function reference. Re-verify the pending-feature caveat before running.
-- =============================================================================
