# MARS — Multifaceted Agentic Reporting System

Decision-support, reporting and modelling layer for organisations running several lines of activity
through several legal entities. Organisational state is reconstructed, not stored: authoritative
basis is append-only and bitemporal; AI is non-authoritative.

## Layout

| Path | Contents |
|---|---|
| `docs/doctrine/` | Canonical doctrine: 00 Project Charter, 16–23 (ontology, architecture, objects, events, temporal model, governance, storage, data model) |
| `docs/design/` | Database design document |
| `db/mars_full.sql` | Full DB snapshot (plain-text `pg_dump`, load order fixed). **Restore source.** Updated by the backup routine |
| `db/mars_schema.sql` | Schema-only snapshot, for readable DDL diffs |
| `db/migrations/` | Numbered additive changes (see its README) |
| `artifacts/` | Simulation documents + `MANIFEST.sha256` (see its README) |
| `ops/backup/` | `mars_backup.ps1` (dump → restore drill → evidence check → commit/push), `register_task.ps1` |
| `ops/tools/` | `mars_dump_shift.py` (load-order fix / year shift), `counts.sql` |
| `ops/baseline/` | One-off build script and shift log of the 2026-12-07 reset baseline |

## Simulated time

The modelled reality runs in **2120–2127** (real data shifted +100 years on 2026-12-07), so it
can never be mistaken for real records. Sentinels: `valid_from` 1901-01-01, `valid_to` 3001-12-31.
`audit.log` and `407_ref_statuses.created_at` carry real system time.
Known artefact: weekdays differ from the source years (2024-01-01 Mon → 2124-01-01 Sat).

## Baseline 2026-12-07 (reset)

Kept: reference tables 401–411, 201 chart of accounts + 405 translations, 001 entities, 002 people,
003 projects, 101 governance identities, 105 shareholdings, 501 arrangements, 502 positions.
Empty: 102, 103, 104, 202, 203, 206, 301, 302, 602, `audit.log`. Migrations 0001–0007 applied.

## Restore

Requires **PostgreSQL 18.x** (the dump uses `\restrict`).

```
createdb -U postgres mars
psql -U postgres -d mars -v ON_ERROR_STOP=1 -f db/mars_full.sql
psql -U postgres -d mars -tA -f ops/tools/counts.sql
```

`ON_ERROR_STOP=1` is mandatory: four CHECK constraints call functions that read other tables, so an
out-of-order dump fails table by table, and without it psql skips the failed tables and still exits 0.
Dumps in this repo are always passed through `mars_dump_shift.py --years 0`, which fixes the order.

Check: `SELECT global.fn_get_budget_rate('EUR','USD', DATE '2124-01-01');` → `1.090000`.

## Backup

1. `%APPDATA%\postgresql\pgpass.conf`: `localhost:5432:*:postgres:<password>`
2. Run once by hand: `powershell -File ops\backup\mars_backup.ps1 -DropScratch`
3. Schedule it: `powershell -File ops\backup\register_task.ps1 -Extra "-DropScratch"` (daily 21:40)

Each run: `pg_dump` (deterministic, `--restrict-key=MARS`) → order fix → restore drill into the scratch DB
`mars_restore_test` + row-count comparison with the live DB → `artifacts/MANIFEST.sha256` → evidence check
(every `source_sha256` in 301/102 must be in the manifest) → one commit with the DB snapshot and the
artifacts → push. A dump that fails the drill is never committed.
Exit codes: 0 OK · 1 failed, nothing committed · 2 committed, evidence check found missing documents.
`-DropScratch` lets the run drop and recreate `mars_restore_test` (a throwaway copy, but a DROP).
