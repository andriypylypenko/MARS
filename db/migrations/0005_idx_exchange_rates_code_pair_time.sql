-- 0005: index matching the rate lookups (fn_get_budget_rate, fn_get_exchange_rate):
-- equality on rate_code + pair, then latest timestamp -> LIMIT 1 reads one index entry.
-- Additive; the existing gd_015 index (pair, time, code) stays for cross-code queries.
CREATE INDEX IF NOT EXISTS gd_015_exchange_rates_code_pair_time_idx
    ON global."401_ref_exchange_rates" (rate_code, base_currency, quote_currency, rate_timestamp DESC);
