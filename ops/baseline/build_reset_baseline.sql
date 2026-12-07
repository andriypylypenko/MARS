-- ONE-OFF BUILD SCRIPT for the 2026-12-07 reset baseline (db/mars_full.sql).
-- DESTRUCTIVE: empties simulation tables. Runs ONLY in a scratch DB named mars_baseline_build;
-- refuses anywhere else. Never run against the live MARS DB.
-- Reset scope decided by Andriy 2026-12-07:
--   kept:    reference 401-411, 201 CoA + 405 translations, 001-003, 101, 105, 501, 502
--   emptied: 102, 103, 104, 202, 203, 206, 301, 302, 602, audit.log
DO $$ BEGIN
  IF current_database() <> 'mars_baseline_build' THEN
    RAISE EXCEPTION 'refusing to run in database % (expected mars_baseline_build)', current_database();
  END IF;
END $$;
BEGIN;
TRUNCATE global."302_evt_primitive_transitions", global."301_evt_events", global."104_gov_commits",
         global."206_fin_allocation_rules", global."203_fin_ruleset_lines", global."202_fin_rulesets",
         global."102_gov_proposals", global."103_gov_delegations", global."602_scen_scenarios",
         audit.log;
COMMIT;
