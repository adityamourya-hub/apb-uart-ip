#!/usr/bin/env bash
# Regenerates docs/demo/*.png from a real run.
# Needs: iverilog, verilator, yosys, python3 + pyslang + matplotlib + pillow.
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p docs/demo
bash scripts/fetch_deps.sh
( time bash scripts/run_regression.sh ) > /tmp/regression_run.txt 2>&1 || { cat /tmp/regression_run.txt >&2; exit 1; }
python3 scripts/demo/term2png.py /tmp/regression_run.txt docs/demo/regression_run.png \
  --cmd '$ bash scripts/fetch_deps.sh && bash scripts/run_regression.sh' --title 'apb-uart-ip: full regression' --width 150
vvp -n simulation/build/smoke_ws2.vvp > /tmp/smoke.txt 2>&1
python3 scripts/demo/term2png.py /tmp/smoke.txt docs/demo/smoke_suite.png \
  --cmd '$ vvp -n simulation/build/smoke_ws2.vvp     # 11 test intents, APB with 2 wait states' \
  --title 'apb-uart-ip: self-checking smoke suite in Icarus Verilog' --width 100
