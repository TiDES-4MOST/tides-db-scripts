-- patch_007_drop_normalise_trigger.sql
-- Apply to existing prod/test databases that have had patch_002 applied.
-- Safe to re-run.
--
-- Why:
--   patch_002 attached trg_normalise_global to the raw classifier tables
--   (snid / superfit / dash / ed). Every classifier write then upserted
--   pipeline_classification_global itself, using the *raw* classifier label
--   as sn_type and an exact-name tides_class lookup (so 'Ibc', 'Ia', 'IIP', ...
--   got tidesclass_id = NULL). The tides_pipe combiners (tom_combiner / m25) are
--   now the sole writers of _global and apply tom_combiner_config.yml, so the
--   trigger only fights them. When a classifier row was written without a
--   tides_specid, the trigger also INSERTed a second, orphan _global row
--   (tides_specid NULL never conflicts), which the TOM then picked up as the
--   "latest" auto classification.
--
-- What this does:
--   1. Drops trg_normalise_global from the four classifier tables and drops
--      the normalise_pipeline_global() function.
--   2. Deletes orphan _global rows written by the trigger (version 'auto-trigger',
--      tides_specid NULL), but only where the target also has a proper
--      per-spectrum _global row, so no target loses its only auto classification.
--   3. Re-attaches NGSF (superfit) rows saved without a tides_specid to their
--      spectrum, where that is unambiguous: the target has exactly one spectrum
--      and no superfit row already exists for it.
--   4. Leaves everything else alone; the SELECTs at the bottom list what remains
--      for manual follow-up (re-run the combiner for those spectra).

SET client_min_messages TO WARNING;
SET search_path = public;

BEGIN;

-- 1. Remove the trigger and its function
DROP TRIGGER IF EXISTS trg_normalise_global ON pipeline_classification_snid;
DROP TRIGGER IF EXISTS trg_normalise_global ON pipeline_classification_superfit;
DROP TRIGGER IF EXISTS trg_normalise_global ON pipeline_classification_dash;
DROP TRIGGER IF EXISTS trg_normalise_global ON pipeline_classification_ed;
DROP FUNCTION IF EXISTS normalise_pipeline_global();

-- 2. Remove orphan trigger rows from _global
DELETE FROM pipeline_classification_global g
 WHERE g.version = 'auto-trigger'
   AND g.tides_specid IS NULL
   AND EXISTS (
         SELECT 1 FROM pipeline_classification_global g2
          WHERE g2.tides_id = g.tides_id
            AND g2.tides_specid IS NOT NULL
       );

-- 3. Re-attach unambiguous NGSF rows to their spectrum
UPDATE pipeline_classification_superfit s
   SET tides_specid = sp.tides_specid
  FROM (
        SELECT tides_id, MIN(tides_specid) AS tides_specid
          FROM tides_spec
         GROUP BY tides_id
        HAVING COUNT(*) = 1
       ) sp
 WHERE s.tides_specid IS NULL
   AND s.tides_id = sp.tides_id
   AND NOT EXISTS (
         SELECT 1 FROM pipeline_classification_superfit s2
          WHERE s2.tides_specid = sp.tides_specid
       )
   -- only one NULL-specid row per target can be moved unambiguously
   AND (SELECT COUNT(*) FROM pipeline_classification_superfit s3
         WHERE s3.tides_id = s.tides_id AND s3.tides_specid IS NULL) = 1;

COMMIT;

-- ---------------------------------------------------------------------------
-- Follow-up report (read-only)
-- ---------------------------------------------------------------------------

-- Trigger should be gone (expect 0 rows)
SELECT tgname, tgrelid::regclass AS on_table
  FROM pg_trigger WHERE tgname = 'trg_normalise_global';

-- _global rows still without a spectrum (targets whose only auto row is an orphan)
SELECT tides_id, id, sn_type, version, created
  FROM pipeline_classification_global
 WHERE tides_specid IS NULL
 ORDER BY tides_id;

-- Per-spectrum _global rows last written by the trigger, not a combiner:
-- raw sn_type, usually NULL tidesclass_id. Re-run the combiner for these.
SELECT tides_id, tides_specid, sn_type, tidesclass_id, created
  FROM pipeline_classification_global
 WHERE version = 'auto-trigger' AND tides_specid IS NOT NULL
 ORDER BY tides_id;

-- NGSF rows still without a spectrum (target has several spectra): re-run NGSF
SELECT tides_id, id, sn_type, probability, created
  FROM pipeline_classification_superfit
 WHERE tides_specid IS NULL
 ORDER BY tides_id;
