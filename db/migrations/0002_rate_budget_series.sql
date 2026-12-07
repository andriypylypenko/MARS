-- Recovered from chat MARS_D_2 (2026-07-23), no-DELETE version. 72 rows, idempotent.
-- Session timezone must be Europe/Kyiv (anchors are local midnight).
SET TIME ZONE 'Europe/Kyiv';
BEGIN;
WITH months AS (
    SELECT g AS m, (TIMESTAMPTZ '2024-01-01' + make_interval(months => g)) AS ts
    FROM generate_series(0, 35) AS g
),
series AS (
    SELECT ts, 'USD'::char(3) AS base_currency, 'UAH'::char(3) AS quote_currency,
           ROUND(38.00 * power(1.008::numeric, m), 6) AS exchange_rate   -- UAH: start 38.00, +0.8%/mo
    FROM months
    UNION ALL
    SELECT ts, 'EUR'::char(3), 'USD'::char(3),
           ROUND(1.0900::numeric, 6)                                     -- EUR/USD: held flat
    FROM months
),
to_insert AS (
    SELECT s.* FROM series s
    WHERE NOT EXISTS (
        SELECT 1 FROM global."401_ref_exchange_rates" r
        WHERE r.base_currency = s.base_currency AND r.quote_currency = s.quote_currency
          AND r.rate_timestamp = s.ts AND r.rate_code = 'rate_budget')
)
INSERT INTO global."401_ref_exchange_rates"
       (rate_id, rate_timestamp, base_currency, quote_currency, exchange_rate, rate_code)
SELECT (SELECT COALESCE(MAX(rate_id),0) FROM global."401_ref_exchange_rates")
         + row_number() OVER (ORDER BY ts, base_currency),
       ts, base_currency, quote_currency, exchange_rate, 'rate_budget'
FROM to_insert;
COMMIT;
