#!/usr/bin/env python3
"""Merge the Python-oracle and Base-R-oracle summaries of one tag into a per-function report.
usage: compare_report.py TAG RESULTSDIR OUTFILE
"""
import csv, sys
tag, rd, out = sys.argv[1], sys.argv[2], sys.argv[3]
def load(p):
    with open(p) as f:
        return {r["function"]: r for r in csv.DictReader(f, delimiter="\t")}
py = load("%s/oracle_%s_summary.tsv" % (rd, tag))
r = load("%s/r_oracle_%s_summary.tsv" % (rd, tag))
cols = ["function", "cases", "py_vs_rust_pass", "py_vs_portable_pass", "rust_vs_portable_pass",
        "max_abs_err_rust_portable", "r_vs_python_pass", "r_vs_rust_pass", "r_vs_portable_pass", "max_abs_err_r_portable"]
with open(out, "w") as o:
    o.write("\t".join(cols) + "\n")
    for fn in list(py.keys()):
        row = [py[fn].get(c, "") for c in cols[:6]] + [r.get(fn, {}).get(c, "") for c in cols[6:]]
        o.write("\t".join(row) + "\n")
