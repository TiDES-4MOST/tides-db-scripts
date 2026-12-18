-- patch_006_tidesclass_public_name.sql
-- Apply to existing TOM databases before deploying the tidestom TidesClass.public_name change.
-- Safe to re-run.
--
-- What this does:
--   1. Adds tides_class.public_name: the label shown on public pages/downloads.
--      NULL means "publish under the internal name", so existing classes are unchanged.
--   2. Adds the internal-only classes 'Galaxy' and 'Noise', both published as 'Unclassified'.

SET client_min_messages TO WARNING;
SET search_path = public;

BEGIN;

ALTER TABLE tides_class
  ADD COLUMN IF NOT EXISTS public_name VARCHAR(50);

INSERT INTO tides_class (name, public_name)
VALUES ('Galaxy', 'Unclassified'),
       ('Noise',  'Unclassified')
ON CONFLICT (name) DO UPDATE SET public_name = EXCLUDED.public_name;

COMMIT;
