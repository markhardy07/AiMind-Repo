-- =============================================================================
-- revoke_security_definer_execute.sql  —  STAGED, forward-only hardening (NOT applied)
-- =============================================================================
-- Status
--   NOT YET APPLIED. Version-controlled for human review. Review and confirm the
--   caveat below, then run manually against production. CI does not apply it.
--
-- Purpose
--   Defense-in-depth: narrow the EXECUTE grants on SECURITY DEFINER functions so
--   that privileged/internal mutations are not directly callable by the PostgREST
--   client roles (anon / authenticated). Supabase's security advisor reported
--   4 anon-executable + 14 authenticated-executable SECURITY DEFINER functions in
--   public (enumerated below).
--
-- RISK: Defense-in-depth.
--   VERIFY no client/frontend calls each function before applying a REVOKE — that
--   is not visible from the DB alone. Functions that self-guard with
--   has_role(auth.uid(),'admin') already REJECT non-admins at runtime; revoking
--   EXECUTE is belt-and-suspenders. In particular, admins authenticate with the
--   `authenticated` role, so if an admin PANEL in the frontend calls any of the
--   admin functions below directly (as `authenticated`), revoking EXECUTE FROM
--   authenticated WILL break that admin path — in that case keep the grant and
--   rely on the has_role guard, or route admin calls through service_role / an
--   edge function. Test each admin workflow after applying.
--
-- Read-only enumeration gathered 2026-12-18 (pg_proc prosecdef=true +
-- has_function_privilege for anon/authenticated).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- CATEGORY (a) — legitimate client RPCs: KEEP AS-IS (no REVOKE)
-- -----------------------------------------------------------------------------
--   current_verified_email()                                [anon + authenticated]
--       returns the caller's own verified email; harmless read.
--   peek_seat_invitation(p_invite_token text)               [anon + authenticated]
--       pre-signup invite lookup by token.
--   verify_certificate(cert_number text)                    [anon + authenticated]
--       public certificate verification.
--   get_module_manifest(p_course_code text, p_language text)      [authenticated]
--       course/module manifest for the enrolled client (reads course_media).
--   accept_seat_invitation(p_invite_token text, p_user_id uuid, p_user_email text)
--                                                                 [authenticated]
--       client accepts a seat invitation.
--   issue_course_certificate(p_course_id uuid)                    [authenticated]
--       client issues its own certificate on completion.
--   redeem_scholarship_seat(p_scholarship_id uuid, p_user_id uuid, p_user_email text)
--                                                                 [authenticated]
--       client redeems a scholarship seat (guarded with has_role / own-identity).
--
-- NOT A CLIENT RPC, but left alone:
--   enforce_module_progress_pace()  [anon + authenticated] — RETURNS trigger.
--       Trigger functions fire as the table owner regardless of EXECUTE grants, so
--       the anon/authenticated grant is inert; no REVOKE needed (revoking is
--       harmless but pointless).
--
-- ALREADY LOCKED DOWN (no anon/authenticated EXECUTE grant) — no action:
--   match_module_chunks(p_module_id uuid, p_query_embedding vector, p_match_count integer)
--       SECURITY DEFINER but NOT granted to anon/authenticated (called via
--       service_role / a definer wrapper). Relevant to the vector move — see
--       move_vector_to_extensions.sql.
--   ensure_enrollment_for_entitlement()  — SECURITY DEFINER, NOT granted to
--       anon/authenticated. Already locked down; no REVOKE required.
-- -----------------------------------------------------------------------------


-- -----------------------------------------------------------------------------
-- CATEGORY (b) — admin / internal mutations a client should not call directly
-- Each self-guards with has_role(auth.uid(),'admin') EXCEPT claim_orphaned_seat_pools
-- (which self-guards by confirmed-email ownership and IS a legitimate authenticated
-- self-service RPC). Proposed REVOKEs below.
-- -----------------------------------------------------------------------------

-- grant_admin_user_sd(target_user uuid, reason text)
--   Grants admin + writes admin_audit. Self-guards: has_role(...,'admin'). Highly
--   sensitive. Rationale: no non-admin client should reach this; anon never should.
--   NOTE: if an admin "grant admin" UI calls this as `authenticated`, keep the
--   authenticated grant and rely on the has_role guard — verify before applying.
REVOKE EXECUTE ON FUNCTION public.grant_admin_user_sd(uuid, text) FROM anon;
REVOKE EXECUTE ON FUNCTION public.grant_admin_user_sd(uuid, text) FROM authenticated;

-- perform_admin_action(p_action text, p_target_table text, p_target_id uuid, p_payload jsonb, p_reason text)
--   Generic admin-audit writer; also called internally (PERFORM) by deactivate_user.
--   Self-guards: has_role(...,'admin'). Internal wrapper — not a client RPC.
REVOKE EXECUTE ON FUNCTION public.perform_admin_action(text, text, uuid, jsonb, text) FROM anon;
REVOKE EXECUTE ON FUNCTION public.perform_admin_action(text, text, uuid, jsonb, text) FROM authenticated;

-- admin_insert_enrollment(enrollment_user uuid, enrollment_course uuid, reason text)
--   Inserts course_enrollments + enrollment_audits. Self-guards: has_role(...,'admin').
REVOKE EXECUTE ON FUNCTION public.admin_insert_enrollment(uuid, uuid, text) FROM anon;
REVOKE EXECUTE ON FUNCTION public.admin_insert_enrollment(uuid, uuid, text) FROM authenticated;

-- admin_module_transcripts(_course_id uuid)
--   Admin-only bulk read of module transcripts. Self-guards: has_role(...,'admin').
--   (Read, not mutation, but admin-scoped — same client-path caveat applies.)
REVOKE EXECUTE ON FUNCTION public.admin_module_transcripts(uuid) FROM anon;
REVOKE EXECUTE ON FUNCTION public.admin_module_transcripts(uuid) FROM authenticated;

-- deactivate_user(p_user_id uuid, p_reason text)
--   Sets users.is_active=false + audit. Self-guards: has_role(...,'admin').
REVOKE EXECUTE ON FUNCTION public.deactivate_user(uuid, text) FROM anon;
REVOKE EXECUTE ON FUNCTION public.deactivate_user(uuid, text) FROM authenticated;

-- claim_orphaned_seat_pools()
--   Mutation (UPDATE seat_pools), BUT a legitimate authenticated SELF-SERVICE RPC:
--   it self-guards by auth.uid() + confirmed email and only claims pools whose
--   admin_email matches the caller's verified email (NOT has_role). Therefore:
--   revoke from anon ONLY (anon has no auth.uid() and already errors); KEEP the
--   authenticated grant so the self-service claim keeps working.
REVOKE EXECUTE ON FUNCTION public.claim_orphaned_seat_pools() FROM anon;
-- (intentionally NOT revoked from authenticated — client self-service path)

-- =============================================================================
-- Summary: 5 admin functions proposed for REVOKE from anon AND authenticated
-- (gated on verifying no admin-frontend call path); claim_orphaned_seat_pools
-- proposed for REVOKE from anon only. ensure_enrollment_for_entitlement and
-- match_module_chunks are already not client-executable. All category (a) RPCs
-- are left untouched.
-- =============================================================================
