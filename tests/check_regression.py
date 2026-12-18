#!/usr/bin/env python3
"""Check a lanque_portable regression script output against the "-- expects ..." comments in the script.

Usage: check_regression.py SCRIPT.sql PSQL_OUTPUT
Each statement in SCRIPT.sql may be preceded by a comment "-- expects VALUE" or
"-- expects ERROR:  SQLSTATE: message". Statements are matched to the output through the
"psql:FILE:LINE:" prefix that psql prints for errors, and through the order of result sets.
Exit status is non-zero if any statement's outcome differs from its expectation.
"""
import re, sys

script, output = sys.argv[1], sys.argv[2]
lines = open(script, encoding="utf-8").read().split("\n")

# statements: (start_line, end_line, expectation or None)
stmts = []
pending = None
i = 0
n = len(lines)
while i < n:
    raw = lines[i]
    s = raw.strip()
    m = re.match(r"--\s*expects\s+(.*)$", s)
    if m:
        pending = m.group(1).strip()
        i += 1
        continue
    if not s or s.startswith("--") or s.startswith("\\") or s.upper().startswith("SET "):
        i += 1
        continue
    start = i + 1
    buf = re.sub(r"\s+--.*$", "", s)  # drop trailing comment
    while not buf.rstrip().endswith(";"):
        i += 1
        buf += " " + re.sub(r"\s+--.*$", "", lines[i].strip())
    stmts.append([start, i + 1, pending])
    pending = None
    i += 1

out = open(output, encoding="utf-8").read().split("\n")
errors = {}   # line -> "SQLSTATE: message"
results = []  # list of list of normalized rows
k = 0
err_re = re.compile(r"^psql:.*?:(\d+):\s+(ERROR|FATAL):\s+(.*)$")
while k < len(out):
    line = out[k]
    m = err_re.match(line)
    if m:
        errors[int(m.group(1))] = m.group(3).strip()
        k += 1
        continue
    # result set: header, separator of dashes, rows, "(N rows)"
    if k + 1 < len(out) and re.match(r"^[-+]+$", out[k + 1].strip()) and "-" in out[k + 1]:
        k += 2
        rows = []
        while k < len(out) and not re.match(r"^\(\d+ rows?\)$", out[k].strip()):
            rows.append(" | ".join(c.strip() for c in out[k].split("|")))
            k += 1
        results.append(rows)
        k += 1
        continue
    k += 1

def norm_expect(e):
    e = re.sub(r"^ERROR:\s+", "", e)
    return e

bad = 0
checked = 0
ri = 0
for start, end, exp in stmts:
    err = None
    for ln in range(start, end + 1):
        if ln in errors:
            err = errors[ln]
    if err is None:
        rows = results[ri] if ri < len(results) else None
        ri += 1
        if rows is None:
            got = "<no result>"
        elif len(rows) == 0:
            got = "<0 rows>"
        else:
            got = " ; ".join(rows)
        if got == "":
            got = "NULL"  # psql prints NULL as empty unless \pset null is set
        else:
            got = " | ".join({"t": "true", "f": "false"}.get(x, x) for x in got.split(" | "))
    else:
        got = "ERROR: " + err
    if exp is None:
        continue
    checked += 1
    want = exp if exp.startswith("ERROR:") else exp
    if want.startswith("ERROR:"):
        ok = got == "ERROR: " + norm_expect(want)
    else:
        ok = got == want
    if not ok:
        bad += 1
        print("MISMATCH line %d: expected %r, got %r" % (start, want, got))

print("statements with expectation: %d, mismatches: %d" % (checked, bad))
sys.exit(1 if bad or checked == 0 else 0)
