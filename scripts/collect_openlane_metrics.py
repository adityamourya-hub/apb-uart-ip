#!/usr/bin/env python3
"""collect_openlane_metrics.py <run_dir> <out.md>
Pulls the signoff metrics out of a LibreLane/OpenLane 2 run (final/metrics.json)
into a Markdown table: area, cell counts, WNS/TNS setup & hold, DRC, LVS, antenna.
Only reports values that exist in the run -- nothing is estimated."""
import json
import os
import sys

run, out = sys.argv[1], sys.argv[2]
m = json.load(open(os.path.join(run, "final", "metrics.json")))
keys = [("design__instance__count", "standard cells"),
        ("design__instance__area", "cell area (um^2)"),
        ("design__die__bbox", "die bbox (um)"),
        ("design__core__area", "core area (um^2)"),
        ("timing__setup__ws", "setup worst slack (ns)"),
        ("timing__setup__tns", "setup TNS (ns)"),
        ("timing__hold__ws", "hold worst slack (ns)"),
        ("timing__setup_vio__count", "setup violations"),
        ("timing__hold_vio__count", "hold violations"),
        ("route__wirelength", "routed wirelength (um)"),
        ("magic__drc_error__count", "Magic DRC errors"),
        ("klayout__drc_error__count", "KLayout DRC errors"),
        ("design__lvs_error__count", "LVS errors"),
        ("route__antenna_violation__count", "antenna violations"),
        ("power__total", "total power (W)")]
with open(out, "w") as f:
    f.write(f"# LibreLane / OpenLane metrics -- {run}\n\n| metric | value |\n|---|---|\n")
    for k, label in keys:
        if k in m:
            f.write(f"| {label} | {m[k]} |\n")
print(open(out).read())
