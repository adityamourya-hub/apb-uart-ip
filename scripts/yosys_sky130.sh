#!/usr/bin/env bash
# =============================================================================
# yosys_sky130.sh -- elaborate + synthesize apb_uart onto SkyWater SKY130
# high-density standard cells (sky130_fd_sc_hd, TT 25C 1.80V).
#
# This one did run. It's the synthesis half of an OpenLane flow, stand-alone
# with Yosys + ABC: real gate-level netlist, cell area, sequential/
# combinational counts and ABC's pre-layout delay estimate. It is NOT signoff --
# no placement, CTS, routing, parasitics or OpenSTA.
#
# Usage: scripts/yosys_sky130.sh [CLOCK_PERIOD_NS=20]
# Needs: yosys >= 0.30, the SKY130 HD Liberty (scripts/fetch_deps.sh)
# =============================================================================
set -euo pipefail
cd "$(dirname "$0")/.."
PERIOD_NS=${1:-20}
LIB=""
for d in third_party/sky130hd ../third_party/sky130hd; do
  [ -f $d/lib/sky130_fd_sc_hd__tt_025C_1v80.lib ] && LIB=$(cd $d/lib && pwd)/sky130_fd_sc_hd__tt_025C_1v80.lib && break
done
[ -n "$LIB" ] || { echo "SKY130 HD Liberty not found: run scripts/fetch_deps.sh"; exit 2; }
OUT=results/asic; mkdir -p $OUT
PS=$((PERIOD_NS * 1000))
# apply the platform don't-use list (as OpenLane / ORFS do)
python3 scripts/trim_liberty.py "$LIB" "$(dirname "$LIB")/../config.mk" $OUT/sky130_fd_sc_hd__tt_025C_1v80.trimmed.lib
LIB_FULL=$LIB
LIB=$OUT/sky130_fd_sc_hd__tt_025C_1v80.trimmed.lib
# ABC script = Yosys' timing-driven mapping script + buffering/sizing + timing report
cat > $OUT/abc_timing.script <<ABC
strash; &get -n; &fraig -x; &put; scorr; dc2; dretime; strash; &get -n; &dch -f; &nf -D $PS; &put
buffer -p; upsize -D $PS; dnsize -D $PS
stime -p
ABC
yosys -l $OUT/yosys_sky130.log -p "
  read_liberty -lib -ignore_miss_dir -setattr blackbox $LIB
  read_verilog -sv rtl/uart_core.sv apb/apb_uart.sv
  hierarchy -check -top apb_uart
  tee -o $OUT/elaboration_stat.txt stat
  synth -top apb_uart -flatten
  dfflibmap -liberty $LIB
  abc -D $PS -liberty $LIB -script $OUT/abc_timing.script
  opt_clean
  hilomap -singleton -hicell sky130_fd_sc_hd__conb_1 HI -locell sky130_fd_sc_hd__conb_1 LO
  setundef -zero
  opt_clean
  tee -o $OUT/synth_stat_sky130.txt stat -liberty $LIB
  check -assert
  write_verilog -noattr -noexpr -nohex -nodec $OUT/apb_uart.sky130hd.v
" > /dev/null
echo "netlist : $OUT/apb_uart.sky130hd.v"
grep -E "Number of cells|Chip area" $OUT/synth_stat_sky130.txt | sed 's/^ */  /'
seq=$(grep -E "sky130_fd_sc_hd__(df|dl|sdf|edf)" $OUT/synth_stat_sky130.txt | awk '{s+=$2} END{print s+0}')
tot=$(grep -E "Number of cells" $OUT/synth_stat_sky130.txt | tail -1 | awk '{print $4}')
echo "  sequential cells: $seq   combinational cells: $((tot - seq))"
grep -E "Delay =" $OUT/yosys_sky130.log | tail -1 | sed 's/^ABC: */  ABC stime (pre-layout, worst comb. path): /' || true
rm -f $OUT/sky130_fd_sc_hd__tt_025C_1v80.trimmed.lib     # 13 MB derived file: regenerate, do not keep
