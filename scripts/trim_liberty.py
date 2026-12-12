#!/usr/bin/env python3
"""
trim_liberty.py <in.lib> <config.mk> <out.lib>
Strips the platform's DONT_USE_CELLS (from the OpenROAD-flow-scripts sky130hd
config.mk) and all lpflow_* power-management cells out of a Liberty file --
the same restriction OpenLane / ORFS apply before synthesis.
"""
import fnmatch
import re
import sys

src, cfg, dst = sys.argv[1:4]
text = open(cfg).read()
m = re.search(r"DONT_USE_CELLS\s*\+?=\s*((?:[^\n]*\\\n)*[^\n]*)", text)
dont = set(m.group(1).replace("\\", " ").split()) if m else set()
patterns = list(dont) + ["sky130_fd_sc_hd__lpflow_*"]

lib = open(src).read()
out, i, removed = [], 0, []
for mm in re.finditer(r'\n\s*cell\s*\(\s*"?([A-Za-z0-9_]+)"?\s*\)\s*\{', lib):
    name = mm.group(1)
    if not any(fnmatch.fnmatch(name, p) for p in patterns):
        continue
    start = mm.start()
    depth, j = 0, mm.end() - 1
    while True:                     # brace-match the cell group
        c = lib[j]
        if c == "{": depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0: break
        j += 1
    out.append(lib[i:start]); i = j + 1
    removed.append(name)
out.append(lib[i:])
open(dst, "w").write("".join(out))
print(f"trim_liberty: removed {len(removed)} cells ({len([r for r in removed if 'lpflow' in r])} lpflow_*)")
