-- 04: derived primitives inherit the parent Event's assertion_time instead of now().
-- Reason: after the +100y shift, now() (real 2026) would assert primitives before their Event (2124+).
-- Doctrine: primitives exist only within the Event; their assertion = the Event's assertion.
-- CREATE OR REPLACE, non-destructive; existing 302 rows untouched (table is empty today).
CREATE OR REPLACE FUNCTION global.fn_generate_primitives() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_line      RECORD;
    v_alloc     RECORD;
    v_coa       RECORD;
    v_amount    numeric;
    v_coa_id    bigint;
    v_direction varchar(8);
BEGIN
    IF NEW.event_status != 'committed' THEN RETURN NEW; END IF;
    IF NEW.amount IS NULL THEN RETURN NEW; END IF;

    FOR v_line IN
        SELECT rl.*
        FROM global."203_fin_ruleset_lines" rl
        WHERE rl.entity_1_id = NEW.entity_id
          AND rl.event_type  = NEW.event_type
          AND (rl.entity_2_id IS NULL OR rl.entity_2_id = NEW.entity_id)
          AND rl.valid_from <= NEW.valid_time
          AND rl.valid_to   >= NEW.valid_time
    LOOP
        IF NOT v_line.has_allocations THEN
            SELECT normal_balance INTO v_coa
            FROM global."201_fin_coa" WHERE coa_id = v_line.coa_id;

            IF v_coa.normal_balance IS NULL THEN
                RAISE EXCEPTION 'normal_balance is NULL for coa_id=% (account_code=%)',
                    v_line.coa_id, v_line.account_code;
            END IF;

            v_direction := CASE
                WHEN v_line.trf_direction IN ('increase','decrease')
                    THEN v_line.trf_direction
                WHEN v_line.trf_direction = 'debit'
                    THEN CASE WHEN v_coa.normal_balance = 'debit'
                         THEN 'increase' ELSE 'decrease' END
                WHEN v_line.trf_direction = 'credit'
                    THEN CASE WHEN v_coa.normal_balance = 'credit'
                         THEN 'increase' ELSE 'decrease' END
            END;

            INSERT INTO global."302_evt_primitive_transitions"
                (event_id, entity_id, transformation_direction,
                 amount, currency_code, valid_time, assertion_time,
                 coa_id, transition_description, primitive_transition_type,
                 scenario_id)
            VALUES
                (NEW.event_id, NEW.entity_id, v_direction,
                 NEW.amount, NEW.currency_code,
                 NEW.valid_time, NEW.assertion_time,
                 v_line.coa_id, v_line.line_description, NEW.event_type,
                 NEW.scenario_id);

        ELSE
            FOR v_alloc IN
                SELECT * FROM global."206_fin_allocation_rules"
                WHERE line_id  = v_line.line_id
                  AND valid_from <= NEW.valid_time
                  AND valid_to   >= NEW.valid_time
            LOOP
                v_amount := NEW.amount * v_alloc.allocation_pct;
                v_coa_id := COALESCE(v_alloc.coa_id, v_line.coa_id);

                SELECT normal_balance INTO v_coa
                FROM global."201_fin_coa" WHERE coa_id = v_coa_id;

                IF v_coa.normal_balance IS NULL THEN
                    RAISE EXCEPTION 'normal_balance is NULL for coa_id=%', v_coa_id;
                END IF;

                v_direction := CASE
                    WHEN v_line.trf_direction IN ('increase','decrease')
                        THEN v_line.trf_direction
                    WHEN v_line.trf_direction = 'debit'
                        THEN CASE WHEN v_coa.normal_balance = 'debit'
                             THEN 'increase' ELSE 'decrease' END
                    WHEN v_line.trf_direction = 'credit'
                        THEN CASE WHEN v_coa.normal_balance = 'credit'
                             THEN 'increase' ELSE 'decrease' END
                END;

                INSERT INTO global."302_evt_primitive_transitions"
                    (event_id, entity_id, transformation_direction,
                     amount, currency_code, valid_time, assertion_time,
                     coa_id, transition_description, primitive_transition_type,
                     scenario_id)
                VALUES
                    (NEW.event_id, NEW.entity_id, v_direction,
                     v_amount, NEW.currency_code,
                     NEW.valid_time, NEW.assertion_time,
                     v_coa_id,
                     v_line.line_description || ' [alloc ' || v_alloc.allocation_pct || ']',
                     NEW.event_type,
                     NEW.scenario_id);
            END LOOP;
        END IF;
    END LOOP;

    RETURN NEW;
END;
$$;
