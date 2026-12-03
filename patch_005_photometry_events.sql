-- Apply to existing TOM databases before deploying photometry event markers.
BEGIN;
ALTER TABLE public.tides_cand
  ADD COLUMN IF NOT EXISTS photometry_events JSONB NOT NULL DEFAULT '{}'::jsonb;
COMMIT;