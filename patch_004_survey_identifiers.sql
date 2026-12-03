-- Apply to existing tidestom databases before deploying the updated TOM.
-- IDs are copied from the separate TiDES ingest database by tides_pipe.
BEGIN;
ALTER TABLE public.tides_cand
  ADD COLUMN IF NOT EXISTS survey_identifiers JSONB NOT NULL DEFAULT '{}'::jsonb;
COMMIT;