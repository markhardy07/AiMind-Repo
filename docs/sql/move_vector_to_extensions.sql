-- =============================================================================
-- move_vector_to_extensions.sql  —  STAGED, forward-only (NOT applied)
-- =============================================================================
-- Status
--   NOT YET APPLIED. Version-controlled for human review.
--
-- Purpose
--   Supabase's security advisor flags the `vector` (pgvector) extension living in
--   the `public` schema (`extension_in_public`). Best practice is a dedicated
--   `extensions` schema. This moves vector v0.8.0 out of public and keeps all
--   embedding queries resolving the `vector` type and the `<=>` distance operator.
--
-- RISK: RAG RISK — test in a branch/staging first.
--   This was previously deferred to the January baseline per
--   security/ignored-findings.json. Do NOT apply to prod without validating
--   embeddings queries. `ALTER EXTENSION vector SET SCHEMA extensions` relocates
--   the `vector` TYPE, its operators (incl. `<=>`), operator classes and support
--   functions. Object OIDs are preserved, so existing columns of type vector stay
--   valid — BUT any code that resolves `vector`/`<=>` BY NAME needs `extensions`
--   on its search_path, or the move will break RAG retrieval.
--
-- Read-only dependency scan gathered 2026-12-18 (project eiyyowygrovwuldjdano)
--   * Extension: vector v0.8.0, currently in schema `public`.
--   * Columns of type vector (1):
--       public.module_transcript_chunks.embedding  vector(1536)
--     (type OID unchanged by the move → column keeps working, no rewrite needed.)
--   * Functions using the vector type / `<=>` operator:
--       public.match_module_chunks(p_module_id uuid, p_query_embedding vector, p_match_count integer)
--         LANGUAGE sql, SECURITY DEFINER, STABLE.
--         Body: `ORDER BY c.embedding <=> p_query_embedding` and
--               `1 - (c.embedding <=> p_query_embedding)` over module_transcript_chunks.
--         search_path = 'public'  <-- MUST add 'extensions' or `<=>`/`vector` stop resolving.
--       public.get_module_manifest(...) already has search_path = 'public','extensions'
--         (does not use vector itself, but already extensions-safe).
--   * match_module_chunks is NOT granted to anon/authenticated (called via
--     service_role / definer wrapper), so the client reaches embeddings through it.
-- =============================================================================

-- STEP 1 — create the target schema (idempotent).
CREATE SCHEMA IF NOT EXISTS extensions;

-- STEP 2 — make `extensions` resolvable by the roles/functions that use pgvector.
-- PostgREST client roles and the definer function must be able to USE the schema
-- and must have it on their search_path so `vector` and `<=>` resolve by name.
GRANT USAGE ON SCHEMA extensions TO anon, authenticated, service_role;

-- STEP 3 — move the extension out of public.
ALTER EXTENSION vector SET SCHEMA extensions;

-- STEP 4 — pin search_path on the function that references `<=>`/vector by name.
-- Without this the SQL body `c.embedding <=> p_query_embedding` fails to find the
-- operator once it no longer lives in `public`.
ALTER FUNCTION public.match_module_chunks(uuid, vector, integer)
  SET search_path = 'public', 'extensions';

-- STEP 5 (verify / optionally set) — ensure the client roles' default search_path
-- includes `extensions` so a PostgREST RPC can resolve the `vector` PARAMETER type
-- of match_module_chunks. Supabase's default usually already includes extensions;
-- confirm with:
--   SHOW search_path;  -- run as each role, or inspect pg_db_role_setting
-- If missing, add it (adjust to your existing value; do NOT drop public/pg_catalog):
--   ALTER ROLE authenticator SET search_path = public, extensions;
--   -- (authenticator is the role PostgREST connects as and from which anon/
--   --  authenticated/service_role inherit the connection search_path)

-- =============================================================================
-- TEST PLAN (run match_module_chunks before AND after; expect identical results)
-- =============================================================================
-- BEFORE the move (baseline), pick a module that has embeddings and capture output:
--   SELECT module_id, count(*) AS n
--   FROM public.module_transcript_chunks
--   WHERE embedding IS NOT NULL
--   GROUP BY module_id ORDER BY n DESC LIMIT 1;   -- note a <module_uuid>
--
--   SELECT * FROM public.match_module_chunks(
--     '<module_uuid>'::uuid,
--     (SELECT embedding FROM public.module_transcript_chunks
--       WHERE module_id = '<module_uuid>'::uuid AND embedding IS NOT NULL LIMIT 1),
--     6);
--   -- record chunk_index / similarity rows.
--
-- Sanity that the operator/type still resolve after the move:
--   SELECT extnamespace::regnamespace FROM pg_extension WHERE extname='vector';  -- expect: extensions
--   SELECT '[1,2,3]'::vector;                                                     -- type resolves
--   SELECT '[1,0]'::vector <=> '[0,1]'::vector;                                   -- operator resolves
--
-- AFTER the move + STEP 4/5, re-run the SAME match_module_chunks call and DIFF:
--   rows, order and similarity values MUST match the BEFORE capture.
-- Also exercise the real client RAG path end-to-end (the app's module-tutor /
-- retrieval call) against a staging branch before touching prod.
--
-- ROLLBACK (if a dependency was missed): move it back, then restore search_path.
--   ALTER EXTENSION vector SET SCHEMA public;
--   ALTER FUNCTION public.match_module_chunks(uuid, vector, integer) SET search_path = 'public';
-- =============================================================================
