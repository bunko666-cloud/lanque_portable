#!/usr/bin/env python3
"""Flatten results/oracle_<tag>_cases.json into a TSV the Base R oracle can read without JSON packages.
usage: export_cases_for_r.py TAG [RESULTSDIR]
Each row: i, function, kind, setup, python_ref, rust_status, rust_value, portable_status, portable_value, args...
Argument literals are separated by the ASCII unit separator (0x1f) in the last column.
"""
import json, sys, os
tag = sys.argv[1]; rd = sys.argv[2] if len(sys.argv) > 2 else "results"
cases = json.load(open(os.path.join(rd, "oracle_%s_cases.json" % tag)))

def split_args(sql):
    i = sql.index("(", sql.index("lanque_"))
    # find matching close paren for the call; series wraps call in array_agg(...)
    depth = 0; args = []; cur = ""; inq = False; j = i
    while j < len(sql):
        ch = sql[j]
        if ch == "'":
            inq = not inq; cur += ch; j += 1; continue
        if not inq:
            if ch in "([":
                depth += 1
                if depth == 1: j += 1; continue
            elif ch in ")]":
                depth -= 1
                if depth == 0:
                    args.append(cur); break
            elif ch == "," and depth == 1:
                args.append(cur); cur = ""; j += 1; continue
        cur += ch; j += 1
    return [a.strip() for a in args]

def esc(x):
    return (x or "").replace("\\", "\\\\").replace("\t", "\\t").replace("\n", "\\n")

with open(os.path.join(rd, "r_oracle_%s_input.tsv" % tag), "w") as o:
    o.write("i\tfunction\tkind\tkey\tpython_ref\trust_status\trust_value\tportable_status\tportable_value\targs\n")
    for c in cases:
        args = split_args(c["sql"])
        o.write("\t".join([str(c["i"]), c["fn"], c["kind"], esc(c["key"]), esc(c["ref"]), c["rust"][0], esc(c["rust"][1]),
                          c["portable"][0], esc(c["portable"][1]), "\x1f".join(args)]) + "\n")
print(len(cases))
