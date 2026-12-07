-- 0006: evidence binding. SHA-256 (lowercase hex) of the source document an Event or
-- Proposal rests on. Matched against artifacts/MANIFEST.sha256 by the backup routine.
-- Additive (ADD COLUMN / constraints / indexes). Requires 301 to hold no DOCUMENT-sourced
-- rows without a hash -> run on the reset baseline (301 empty).

ALTER TABLE global."301_evt_events"
    ADD COLUMN IF NOT EXISTS source_sha256 text;
ALTER TABLE global."301_evt_events"
    ADD CONSTRAINT gd_001_events_source_sha256_fmt_chk
        CHECK (source_sha256 IS NULL OR source_sha256 ~ '^[0-9a-f]{64}$'),
    -- judgment call: an Event that claims a DOCUMENT source must bind that document
    ADD CONSTRAINT gd_001_events_document_hash_required_chk
        CHECK (source_type <> 'DOCUMENT' OR source_sha256 IS NOT NULL);
COMMENT ON COLUMN global."301_evt_events".source_sha256 IS
    'SHA-256 (lowercase hex) of the source document named in source_ref. Mandatory when source_type = DOCUMENT.';

ALTER TABLE global."102_gov_proposals"
    ADD COLUMN IF NOT EXISTS source_sha256 text;
ALTER TABLE global."102_gov_proposals"
    ADD CONSTRAINT gd_021_proposals_source_sha256_fmt_chk
        CHECK (source_sha256 IS NULL OR source_sha256 ~ '^[0-9a-f]{64}$');
COMMENT ON COLUMN global."102_gov_proposals".source_sha256 IS
    'Optional SHA-256 (lowercase hex) of the source artifact in source_ref.';

-- equality-only lookup on a 64-char key ("which events rest on this document?"):
-- the one place in the schema where a HASH index is the natural fit.
CREATE INDEX IF NOT EXISTS gd_001_events_source_sha256_hidx
    ON global."301_evt_events" USING hash (source_sha256);
CREATE INDEX IF NOT EXISTS gd_021_proposals_source_sha256_hidx
    ON global."102_gov_proposals" USING hash (source_sha256);
