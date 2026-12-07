# db/migrations

Numbered, additive, re-runnable changes to the schema or reference data. No DELETE / DROP of data.

| # | Change | In baseline |
|---|---|---|
| 0001 | Statutory position names get the entity name appended | yes |
| 0002 | 72-row `rate_budget` FX series (USD/UAH +0.8%/mo from 38.00; EUR/USD 1.09) — dated 2024–2026 as written in July, the baseline holds it shifted to 2124–2126 | yes |
| 0003 | `fn_get_budget_rate(base, quote, date)` | yes |
| 0004 | `fn_generate_primitives`: primitives inherit the Event's `assertion_time` | yes |
| 0005 | Index `(rate_code, base, quote, rate_timestamp DESC)` on 401 | yes |
| 0006 | `source_sha256` on 301 (mandatory for DOCUMENT sources) and 102, hash indexes | yes |
| 0007 | Align all sequences with MAX(id) (401 sequence was behind the 0002 rows) | yes |

`db/mars_full.sql` already contains 0001–0007. They are kept as the record of each change.
New changes: next free number, `NNNN_short_name.sql`, then apply to the live DB; the next backup
run captures the result in `db/mars_full.sql` and `db/mars_schema.sql`.
