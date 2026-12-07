-- 0007: align every column-owned sequence / identity with MAX(id) of its table.
-- Fixes 401.rate_id: sequence at 25822 while rate_budget rows (inserted with MAX()+n)
-- reach 25894 -> next default insert would raise a duplicate key. Empty tables -> next id 1.
-- Non-destructive; idempotent.
DO $$
DECLARE r record; v_max bigint;
BEGIN
  FOR r IN
    SELECT s.oid::regclass AS seq, t.oid::regclass AS tbl, a.attname AS col
    FROM pg_class s
    JOIN pg_depend d ON d.objid = s.oid AND d.classid = 'pg_class'::regclass AND d.deptype IN ('a','i')
    JOIN pg_class t ON t.oid = d.refobjid
    JOIN pg_attribute a ON a.attrelid = t.oid AND a.attnum = d.refobjsubid
    WHERE s.relkind = 'S'
  LOOP
    EXECUTE format('SELECT max(%I) FROM %s', r.col, r.tbl) INTO v_max;
    IF v_max IS NULL THEN
      PERFORM setval(r.seq, 1, false);
    ELSE
      PERFORM setval(r.seq, v_max, true);
    END IF;
  END LOOP;
END $$;
