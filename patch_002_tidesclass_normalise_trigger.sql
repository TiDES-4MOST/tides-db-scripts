-- patch_002_tidesclass_columns.sql
-- Apply to existing prod/test databases initialised before this change.
-- Safe to re-run: uses IF NOT EXISTS / IF EXISTS guards throughout.
--
-- What this does:
--   1. Adds tidesclass_id FK to pipeline_classification_global
--   2. Adds tidesclass_subclass_id FK to pipeline_classification_global
--   3. Back-fills tidesclass_id for existing rows via exact name match
--      (subclass back-fill requires re-running the tides combiner)

SET client_min_messages TO WARNING;
SET search_path = public;

BEGIN;

-- 1. Add tidesclass_id FK column (idempotent)
ALTER TABLE pipeline_classification_global
    ADD COLUMN IF NOT EXISTS tidesclass_id INTEGER
        REFERENCES tides_class(id)
        ON UPDATE CASCADE
        ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_pclass_global_tidesclass
    ON pipeline_classification_global(tidesclass_id);

-- 2. Add tidesclass_subclass_id FK column (idempotent)
ALTER TABLE pipeline_classification_global
    ADD COLUMN IF NOT EXISTS tidesclass_subclass_id INTEGER
        REFERENCES tides_class_subclass(id)
        ON UPDATE CASCADE
        ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_pclass_global_tidessubclass
    ON pipeline_classification_global(tidesclass_subclass_id);

-- 3. Back-fill tidesclass_id for existing rows
--    Maps M25 coarse classes to canonical TidesClass names.
UPDATE pipeline_classification_global g
   SET tidesclass_id = c.id
  FROM tides_class c
 WHERE c.name = CASE g.sn_type
                  WHEN 'Ia'    THEN 'SNIa'
                  WHEN 'Ibc'   THEN 'SNIbc'
                  WHEN 'II'    THEN 'SNII'
                  WHEN 'SL'    THEN 'SLSN-I'
                  WHEN 'Non'   THEN 'Other'
                  WHEN 'other' THEN 'Other'
                  ELSE g.sn_type  -- may match directly for fine-grained rows
                END
   AND g.tidesclass_id IS NULL;

-- tidesclass_subclass_id back-fill requires re-running the tides_combiner
-- against existing spectra (snid results must be present in
-- pipeline_classification_snid). This is intentionally left out of this patch.

COMMIT;

-- Apply to existing prod/test databases that were initialised before this change.
-- Safe to re-run: uses IF NOT EXISTS / CREATE OR REPLACE / DROP IF EXISTS.
--
-- What this does:
--   1. Adds tidesclass_id FK column to pipeline_classification_global
--   2. Creates (or replaces) the normalise_pipeline_global trigger function
--   3. Attaches the trigger to all four raw classifier tables
--   4. Back-fills tidesclass_id for any existing rows in _global

SET client_min_messages TO WARNING;
SET search_path = public;

BEGIN;

-- 1. Add the FK column (idempotent)
ALTER TABLE pipeline_classification_global
    ADD COLUMN IF NOT EXISTS tidesclass_id INTEGER
        REFERENCES tides_class(id)
        ON UPDATE CASCADE
        ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_pclass_global_tidesclass
    ON pipeline_classification_global(tidesclass_id);

-- 2. Create / replace the trigger function
CREATE OR REPLACE FUNCTION normalise_pipeline_global()
RETURNS TRIGGER LANGUAGE plpgsql AS
$$
DECLARE
    v_specid       BIGINT;
    v_tides_id     INTEGER;
    v_sn_type      TEXT;
    v_probability  DOUBLE PRECISION;
    v_z            DOUBLE PRECISION;
    v_zerr         DOUBLE PRECISION;
    v_phase        DOUBLE PRECISION;
    v_tidesclass   INTEGER;
BEGIN
    v_specid   := NEW.tides_specid;
    v_tides_id := NEW.tides_id;

    SELECT sn_type, probability, z, zerr, phase
    INTO   v_sn_type, v_probability, v_z, v_zerr, v_phase
    FROM (
        SELECT sn_type, probability, z, zerr, phase
          FROM pipeline_classification_snid
         WHERE tides_specid = v_specid
        UNION ALL
        SELECT sn_type, probability, z, NULL AS zerr, NULL AS phase
          FROM pipeline_classification_superfit
         WHERE tides_specid = v_specid
        UNION ALL
        SELECT sn_type, probability, z, NULL AS zerr, NULL AS phase
          FROM pipeline_classification_dash
         WHERE tides_specid = v_specid
        UNION ALL
        SELECT sn_type, probability, NULL AS z, NULL AS zerr, NULL AS phase
          FROM pipeline_classification_ed
         WHERE tides_specid = v_specid
    ) combined
    WHERE probability IS NOT NULL
    ORDER BY probability DESC
    LIMIT 1;

    IF v_sn_type IS NULL THEN
        v_sn_type     := NEW.sn_type;
        v_probability := NEW.probability;
    END IF;

    SELECT id INTO v_tidesclass
      FROM tides_class
     WHERE name = v_sn_type
     LIMIT 1;

    INSERT INTO pipeline_classification_global
        (tides_id, tides_specid, sn_type, tidesclass_id, probability, z, zerr, phase, version)
    VALUES
        (v_tides_id, v_specid, v_sn_type, v_tidesclass, v_probability,
         v_z, v_zerr, v_phase, 'auto-trigger')
    ON CONFLICT (tides_specid) DO UPDATE SET
        sn_type       = EXCLUDED.sn_type,
        tidesclass_id = EXCLUDED.tidesclass_id,
        probability   = EXCLUDED.probability,
        z             = EXCLUDED.z,
        zerr          = EXCLUDED.zerr,
        phase         = EXCLUDED.phase,
        version       = EXCLUDED.version;

    RETURN NEW;
END;
$$;

-- 3. Attach trigger to each raw classifier table
DROP TRIGGER IF EXISTS trg_normalise_global ON pipeline_classification_snid;
CREATE TRIGGER trg_normalise_global
    AFTER INSERT OR UPDATE ON pipeline_classification_snid
    FOR EACH ROW EXECUTE FUNCTION normalise_pipeline_global();

DROP TRIGGER IF EXISTS trg_normalise_global ON pipeline_classification_superfit;
CREATE TRIGGER trg_normalise_global
    AFTER INSERT OR UPDATE ON pipeline_classification_superfit
    FOR EACH ROW EXECUTE FUNCTION normalise_pipeline_global();

DROP TRIGGER IF EXISTS trg_normalise_global ON pipeline_classification_dash;
CREATE TRIGGER trg_normalise_global
    AFTER INSERT OR UPDATE ON pipeline_classification_dash
    FOR EACH ROW EXECUTE FUNCTION normalise_pipeline_global();

DROP TRIGGER IF EXISTS trg_normalise_global ON pipeline_classification_ed;
CREATE TRIGGER trg_normalise_global
    AFTER INSERT OR UPDATE ON pipeline_classification_ed
    FOR EACH ROW EXECUTE FUNCTION normalise_pipeline_global();

-- 4. Back-fill tidesclass_id for existing rows in _global
UPDATE pipeline_classification_global g
   SET tidesclass_id = c.id
  FROM tides_class c
 WHERE g.sn_type = c.name
   AND g.tidesclass_id IS NULL;

COMMIT;
