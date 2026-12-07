-- Recovered from chat MARS_D_2 (2026-07-23). CREATE OR REPLACE, non-destructive.
CREATE OR REPLACE FUNCTION global.fn_get_budget_rate(
    p_base  character,
    p_quote character,
    p_date  date
) RETURNS numeric
LANGUAGE plpgsql
AS $$
DECLARE v_rate numeric;
BEGIN
    IF TRIM(p_base) = TRIM(p_quote) THEN RETURN 1.0; END IF;
    IF p_base IS NULL OR p_quote IS NULL OR p_date IS NULL THEN
        RAISE EXCEPTION 'fn_get_budget_rate: NULL input — base=%, quote=%, date=%', p_base, p_quote, p_date;
    END IF;

    -- direct budget rate, carry-forward (latest anchor on/before date)
    SELECT exchange_rate INTO v_rate
    FROM global."401_ref_exchange_rates"
    WHERE rate_code = 'rate_budget'
      AND base_currency = p_base AND quote_currency = p_quote
      AND rate_timestamp::date <= p_date
    ORDER BY rate_timestamp DESC LIMIT 1;
    IF FOUND THEN RETURN v_rate; END IF;

    -- inverse budget rate, carry-forward (e.g. UAH→USD from USD/UAH)
    SELECT ROUND(1.0 / exchange_rate, 10) INTO v_rate
    FROM global."401_ref_exchange_rates"
    WHERE rate_code = 'rate_budget'
      AND base_currency = p_quote AND quote_currency = p_base
      AND exchange_rate > 0
      AND rate_timestamp::date <= p_date
    ORDER BY rate_timestamp DESC LIMIT 1;
    IF FOUND THEN RETURN v_rate; END IF;

    -- forward-fill (earliest anchor) for dates before the series starts
    SELECT exchange_rate INTO v_rate
    FROM global."401_ref_exchange_rates"
    WHERE rate_code = 'rate_budget'
      AND base_currency = p_base AND quote_currency = p_quote
    ORDER BY rate_timestamp ASC LIMIT 1;
    IF FOUND THEN RETURN v_rate; END IF;

    SELECT ROUND(1.0 / exchange_rate, 10) INTO v_rate
    FROM global."401_ref_exchange_rates"
    WHERE rate_code = 'rate_budget'
      AND base_currency = p_quote AND quote_currency = p_base
      AND exchange_rate > 0
    ORDER BY rate_timestamp ASC LIMIT 1;
    IF FOUND THEN RETURN v_rate; END IF;

    RAISE EXCEPTION 'No rate_budget rate for %/% near %', p_base, p_quote, p_date;
END;
$$;
ALTER FUNCTION global.fn_get_budget_rate(character, character, date) OWNER TO postgres;
