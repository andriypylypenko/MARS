#!/usr/bin/env python3
"""
mars_dump_shift.py — shift the simulated "past reality" of a MARS plain-text pg_dump
by N years (default +100) by editing the dump text, and fix COPY load order so the
dump restores without CHECK-constraint failures.

Usage:
    python mars_dump_shift.py IN.sql OUT.sql [--years 100] [--log shift_log.tsv]
    python mars_dump_shift.py IN.sql OUT.sql --years 0      # load-order fix only

Rules (agreed 2026-12-07):
  * Only COPY data is touched; DDL, functions, views, defaults are left as they are.
  * Sentinels are never shifted: any value with year <= 1901 or >= 3000.
  * audit.log and SKIP_COLUMNS (DEFAULT now() system timestamps) are not shifted.
  * Dates/timestamps in every other table shift by N years, both valid-time and
    assertion-time columns, plus dates of birth.
  * timestamptz values keep their local clock time in Europe/Kyiv; the UTC offset is
    recomputed for the target date, because DST change-over days differ between years.
  * Integer year columns listed in YEAR_COLUMNS shift by N.
  * Four-digit years 2010–2039 inside free-text columns (TEXT_COLUMNS) shift by N.
    Every text change goes to the log so it can be reviewed.
  * Load order: 407_ref_statuses is loaded first (CHECK functions on 104/301/602 read
    it); 502_hr_positions rows are ordered so every superior comes before its
    subordinates (self-referencing CHECK).
"""
import argparse, re, sys, datetime as dt
from zoneinfo import ZoneInfo

KYIV = ZoneInfo("Europe/Kyiv")
SKIP_TABLES = {"audit.log"}
# system-time columns (DEFAULT now()) stay real, like audit.log
SKIP_COLUMNS = {('global."407_ref_statuses"', "created_at")}
YEAR_COLUMNS = {('global."402_ref_inflation_rates"', "applicable_year")}
TEXT_COLUMN_RX = re.compile(r"(name|description|notes|reason)$")
FIRST_TABLES = ['global."407_ref_statuses"']

COPY_RX = re.compile(r'^COPY (\S+) \((.*?)\) FROM stdin;\n(.*?)^\\\.\n', re.M | re.S)
TS_RX = re.compile(
    r'^(\d{4})-(\d{2})-(\d{2})'                    # date
    r'(?:([ T])(\d{2}):(\d{2}):(\d{2})(\.\d+)?'    # optional time
    r'([+-]\d{2}(?::\d{2}){0,2})?)?$'              # optional offset
)
TEXT_YEAR_RX = re.compile(r'(?<!\d)(20[1-3]\d)(?!\d)')


def is_sentinel(year):
    return year <= 1901 or year >= 3000


def fmt_offset(td):
    secs = int(td.total_seconds())
    sign = "+" if secs >= 0 else "-"
    secs = abs(secs)
    h, rem = divmod(secs, 3600)
    m, s = divmod(rem, 60)
    out = f"{sign}{h:02d}"
    if m or s:
        out += f":{m:02d}"
    if s:
        out += f":{s:02d}"
    return out


def parse_offset(o):
    sign = -1 if o[0] == "-" else 1
    parts = [int(x) for x in o[1:].split(":")] + [0, 0]
    return sign * dt.timedelta(hours=parts[0], minutes=parts[1], seconds=parts[2])


def shift_value(v, years):
    m = TS_RX.match(v)
    if not m:
        return None
    y, mo, d = int(m.group(1)), int(m.group(2)), int(m.group(3))
    if is_sentinel(y):
        return None
    ny = y + years
    dt.date(ny, mo, d)  # raises on an impossible date, e.g. 2000-02-29 -> 2100-02-29
    if m.group(4) is None:
        return f"{ny:04d}-{mo:02d}-{d:02d}"
    sep, hh, mi, ss = m.group(4), int(m.group(5)), int(m.group(6)), int(m.group(7))
    frac, off = m.group(8) or "", m.group(9)
    body = f"{ny:04d}-{mo:02d}-{d:02d}{sep}{hh:02d}:{mi:02d}:{ss:02d}{frac}"
    if off is None:
        return body
    # Keep the Kyiv wall-clock time when the source offset matches Kyiv's offset then.
    src = dt.datetime(y, mo, d, hh, mi, ss, tzinfo=dt.timezone(parse_offset(off)))
    if src.astimezone(KYIV).utcoffset() == parse_offset(off):
        tgt = dt.datetime(ny, mo, d, hh, mi, ss, tzinfo=KYIV)
        return body + fmt_offset(tgt.utcoffset())
    return body + off  # non-Kyiv offset: keep as is


def order_502(rows, cols):
    i_id, i_sup = cols.index("position_id"), cols.index("position_superior_id")
    by_id = {r.split("\t")[i_id]: r for r in rows}
    done, out = set(), []

    def visit(pid, stack=()):
        if pid in done or pid not in by_id:
            return
        if pid in stack:
            raise SystemExit(f"cycle in 502 superiors at {pid}")
        sup = by_id[pid].split("\t")[i_sup]
        if sup != r"\N":
            visit(sup, stack + (pid,))
        done.add(pid)
        out.append(by_id[pid])

    for r in rows:
        visit(r.split("\t")[i_id])
    # depth per row; one COPY per depth level, because a STABLE CHECK function does
    # not see rows inserted earlier by the same COPY statement
    depth = {}
    for r in out:
        f = r.split("\t")
        depth[f[i_id]] = 0 if f[i_sup] == r"\N" else depth[f[i_sup]] + 1
    levels = {}
    for r in out:
        levels.setdefault(depth[r.split("\t")[i_id]], []).append(r)
    return [levels[k] for k in sorted(levels)]


def shift_rows(rows, table, cols, years, log):
    if not years or table in SKIP_TABLES:
        return rows
    out = []
    for r in rows:
        f = r.split("\t")
        for i, v in enumerate(f):
            col = cols[i]
            if v == r"\N" or (table, col) in SKIP_COLUMNS:
                continue
            nv = None
            if (table, col) in YEAR_COLUMNS:
                if not is_sentinel(int(v)):
                    nv = str(int(v) + years)
            else:
                nv = shift_value(v, years)
                if nv is None and TEXT_COLUMN_RX.search(col):
                    t2 = TEXT_YEAR_RX.sub(lambda x: str(int(x.group(1)) + years), v)
                    if t2 != v:
                        nv = t2
                        log.append((table, col, f[0], "text", v, t2))
            if nv is not None:
                f[i] = nv
        out.append("\t".join(f))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("src"); ap.add_argument("dst")
    ap.add_argument("--years", type=int, default=100)
    ap.add_argument("--log", default=None)
    a = ap.parse_args()

    text = open(a.src, encoding="utf-8").read()
    log = []
    blocks = []  # (start, end, table, new_block_text)

    for m in COPY_RX.finditer(text):
        table, cols = m.group(1), [c.strip().strip('"') for c in m.group(2).split(",")]
        rows = m.group(3).split("\n")[:-1] if m.group(3) else []
        groups = [rows]
        if table == 'global."502_hr_positions"':
            groups = order_502(rows, cols)
        new_groups = []
        for rows in groups:
            new_groups.append(shift_rows(rows, table, cols, a.years, log))
        head = f"COPY {table} ({m.group(2)}) FROM stdin;\n"
        new = "\n".join(head + "".join(r + "\n" for r in g) + "\\.\n" for g in new_groups)
        blocks.append((m.start(), m.end(), table, new))

    # Re-assemble, moving FIRST_TABLES blocks to the slot of the first COPY block.
    first = [b for t in FIRST_TABLES for b in blocks if b[2] == t]
    out, pos = [], 0
    for k, (s, e, t, new) in enumerate(blocks):
        out.append(text[pos:s])
        if k == 0:
            out.extend(b[3] + "\n" for b in first)
        if t not in FIRST_TABLES:
            out.append(new)
        pos = e
    out.append(text[pos:])
    open(a.dst, "w", encoding="utf-8", newline="\n").write("".join(out))

    if a.log:
        with open(a.log, "w", encoding="utf-8") as fh:
            fh.write("table\tcolumn\trow_key\tkind\tbefore\tafter\n")
            for row in log:
                fh.write("\t".join(row) + "\n")
    print(f"blocks={len(blocks)} years={a.years} text_changes={len(log)}", file=sys.stderr)


if __name__ == "__main__":
    main()
