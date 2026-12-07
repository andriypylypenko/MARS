-- Recovered from chat MARS_D_2 (2026-07-23). Run once on the July dump; idempotent.
BEGIN;
UPDATE global."502_hr_positions" AS p
SET    position_name = p.position_name || ', ' || e.normalized_name
FROM   global."001_core_entities" AS e
WHERE  p.entity_id      = e.entity_id
  AND  p.position_class = 'statutory'
  AND  p.position_name NOT LIKE '%' || e.normalized_name || '%';  -- idempotency guard
COMMIT;
