-- Apply before deploying spectrum-specific human classification.
-- Existing rows remain unassigned: obs_id is not a TiDES spectrum ID.
BEGIN;

ALTER TABLE public.human_classifications
  ADD COLUMN IF NOT EXISTS tides_specid BIGINT;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.human_classifications'::regclass
      AND conname = 'human_classifications_spectrum_fk'
  ) THEN
    ALTER TABLE public.human_classifications
      ADD CONSTRAINT human_classifications_spectrum_fk
      FOREIGN KEY (tides_specid) REFERENCES public.tides_spec(tides_specid)
      ON DELETE SET NULL;
  END IF;
END $$;

-- Fails rather than silently deleting existing duplicates, if any exist.
CREATE UNIQUE INDEX IF NOT EXISTS human_classifications_person_spec_uniq
  ON public.human_classifications(person_id, tides_specid)
  WHERE person_id IS NOT NULL AND tides_specid IS NOT NULL;

COMMIT;