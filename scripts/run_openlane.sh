#!/usr/bin/env bash
# =============================================================================
# run_openlane.sh -- full RTL-to-GDSII run of apb_uart with LibreLane (the
# maintained successor of OpenLane 2) on SkyWater SKY130 (sky130A, sky130_fd_sc_hd).
#
# Never actually ran in this repo -- there was no OpenLane/LibreLane, OpenROAD,
# or Docker-registry access here. It's ready to run where those exist.
# Stages: synthesis -> floorplan -> PDN -> placement -> CTS -> global/
# detailed routing -> parasitic extraction -> STA (multi-corner) -> DRC (Magic,
# KLayout) -> LVS (Netgen) -> GDSII.
#
# Setup (pick one; see docs/ASIC_FLOW.md):
#   Nix (recommended by LibreLane):
#     nix-shell --pure ~/librelane/shell.nix      (after: git clone https://github.com/librelane/librelane ~/librelane)
#   Docker:
#     python3 -m pip install librelane ; then use --dockerized below
#   PDK: fetched automatically via ciel (PDK_ROOT defaults to ~/.ciel)
# =============================================================================
set -euo pipefail
cd "$(dirname "$0")/../openlane"
if command -v librelane >/dev/null 2>&1; then
  librelane ${DOCKER:+--dockerized} config.json
elif python3 -c "import librelane" 2>/dev/null; then
  python3 -m librelane ${DOCKER:+--dockerized} config.json
elif command -v openlane >/dev/null 2>&1; then
  sed 's/"IO_PIN_ORDER_CFG"/"FP_PIN_ORDER_CFG"/' config.json > config.openlane2.json
  openlane ${DOCKER:+--dockerized} config.openlane2.json
else
  echo "Neither LibreLane nor OpenLane 2 is installed. See the setup notes at the top of this script."
  exit 2
fi
# After a successful run, collect metrics into ../results/asic/:
RUN=$(ls -td runs/*/ | head -1)
python3 ../scripts/collect_openlane_metrics.py "$RUN" ../results/asic/openlane_metrics.md
