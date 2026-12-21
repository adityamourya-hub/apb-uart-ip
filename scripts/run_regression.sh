#!/usr/bin/env bash
# =============================================================================
# regression for the APB UART project (verification + ASIC synthesis)
#   lint -> smoke suite (Icarus, 0 and 2 APB wait states) -> smoke suite with
#   bound SVA (Verilator --assert, 0 and 2 wait states) -> UVM compile +
#   elaboration against Accellera UVM (slang) -> SKY130 synthesis (Yosys/ABC)
#   -> gate-level simulation of the SKY130 netlist [-> mutation]
#   scripts/run_regression.sh [--mutation]          (from the project root)
# Never ran here: UVM simulation, OpenLane/LibreLane P&R.
# =============================================================================
set -uo pipefail
cd "$(dirname "$0")/.."
LOG=results/logs; mkdir -p $LOG simulation/build
SUMMARY=results/regression_summary.txt; : > $SUMMARY
pass=0; fail=0
record() { printf "%-56s %s %s\n" "$1" "$2" "${3:-}" | tee -a $SUMMARY
           if [ "$2" = PASS ]; then pass=$((pass+1)); else fail=$((fail+1)); fi; }
RTL="rtl/uart_core.sv apb/apb_uart.sv"
SVA="simulation/sva_binds.sv uvm/sva/apb_protocol_checker.sv uvm/sva/apb_uart_sva.sv"
echo "APB UART regression  $(date -u +%Y-%m-%dT%H:%M:%SZ)" | tee -a $SUMMARY
echo "iverilog: $(iverilog -V 2>&1 | head -1) | verilator: $(verilator --version) | yosys: $(yosys -V) | pyslang: $(python3 -c 'import pyslang;print(pyslang.__version__)')" | tee -a $SUMMARY
echo "-------------------------------------------------------------------------------" | tee -a $SUMMARY

scripts/lint.sh > $LOG/lint.log 2>&1 && record "lint (verilator -Wall)" PASS || record "lint" FAIL

for ws in 0 2; do
  iverilog -g2012 -DWAIT_STATES=$ws -o simulation/build/smoke_ws$ws.vvp simulation/tb_apb_uart_smoke.sv $RTL > $LOG/build_iverilog_ws$ws.log 2>&1 &&
  vvp -n simulation/build/smoke_ws$ws.vvp > $LOG/smoke_iverilog_ws$ws.log 2>&1 &&
  grep -q "TEST tb_apb_uart_smoke (WS=$ws): PASS" $LOG/smoke_iverilog_ws$ws.log \
    && record "smoke suite, 11 tests, Icarus, APB wait states=$ws" PASS || record "smoke suite Icarus ws=$ws" FAIL "(see $LOG/smoke_iverilog_ws$ws.log)"
done

for ws in 0 2; do
  rm -rf simulation/vbuild_ws$ws
  if verilator --binary --timing --assert -Wno-fatal -Wno-lint -Wno-style -DWAIT_STATES=$ws \
       --top-module tb_apb_uart_smoke -Mdir simulation/vbuild_ws$ws -o smoke_sva \
       simulation/tb_apb_uart_smoke.sv $SVA $RTL > $LOG/verilator_build_ws$ws.log 2>&1; then
    simulation/vbuild_ws$ws/smoke_sva > $LOG/smoke_verilator_sva_ws$ws.log 2>&1 &&
    grep -q "TEST tb_apb_uart_smoke (WS=$ws): PASS" $LOG/smoke_verilator_sva_ws$ws.log && ! grep -q "Assertion failed" $LOG/smoke_verilator_sva_ws$ws.log \
      && record "smoke suite + 15 bound SVA properties, Verilator, ws=$ws" PASS || record "smoke + SVA Verilator ws=$ws" FAIL "(see $LOG/smoke_verilator_sva_ws$ws.log)"
  else record "smoke + SVA Verilator build ws=$ws" FAIL "(see $LOG/verilator_build_ws$ws.log)"; fi
done

python3 scripts/elaborate_uvm.py > $LOG/uvm_elab_ws0.log 2>&1 && record "UVM env compile+elaborate (slang + uvm-core), ws=0" PASS || record "UVM elaboration ws=0" FAIL "(see $LOG/uvm_elab_ws0.log)"
cp results/uvm_elaboration.log $LOG/uvm_elaboration_detail_ws0.log 2>/dev/null
python3 scripts/elaborate_uvm.py --define APB_WAIT_STATES=2 > $LOG/uvm_elab_ws2.log 2>&1 && record "UVM env compile+elaborate (slang + uvm-core), ws=2" PASS || record "UVM elaboration ws=2" FAIL

if scripts/yosys_sky130.sh 20 > $LOG/yosys_sky130.log 2>&1 && grep -q "Found and reported 0 problems" results/asic/yosys_sky130.log; then
  record "SKY130 HD synthesis (Yosys+ABC, 20 ns, check clean)" PASS
else record "SKY130 synthesis" FAIL "(see $LOG/yosys_sky130.log)"; fi

# functional cell models for the cells used in the netlist (derived from Liberty)
LIBDIR=""; for d in third_party/sky130hd ../third_party/sky130hd; do [ -d $d/lib ] && LIBDIR=$d && break; done
python3 scripts/trim_liberty.py $LIBDIR/lib/sky130_fd_sc_hd__tt_025C_1v80.lib $LIBDIR/config.mk /tmp/p3_trim.lib > /dev/null
cells=$(grep -oE "sky130_fd_sc_hd__[a-z0-9_]+" results/asic/apb_uart.sky130hd.v | sort -u)
sel=$(for c in $cells; do printf "select -add %s; " $c; done)
yosys -q -p "read_liberty -ignore_miss_func /tmp/p3_trim.lib; select -none; $sel write_verilog -selected -noattr results/asic/sky130_fd_sc_hd_cells_func.v" > /dev/null 2>&1
rm -f /tmp/p3_trim.lib
iverilog -g2012 -DGLS -o simulation/build/smoke_gls.vvp simulation/tb_apb_uart_smoke.sv results/asic/apb_uart.sky130hd.v results/asic/sky130_fd_sc_hd_cells_func.v &&
vvp -n simulation/build/smoke_gls.vvp > $LOG/smoke_gls_sky130.log 2>&1 &&
grep -q "TEST tb_apb_uart_smoke (WS=0): PASS" $LOG/smoke_gls_sky130.log \
  && record "gate-level sim of SKY130 netlist (smoke suite, zero-delay)" PASS || record "gate-level simulation" FAIL "(see $LOG/smoke_gls_sky130.log)"

if [ "${1:-}" = "--mutation" ]; then
  python3 scripts/mutation_check.py > $LOG/mutation.log 2>&1 && record "mutation check (8 injected bugs killed)" PASS || record "mutation check" FAIL
fi
echo "-------------------------------------------------------------------------------" | tee -a $SUMMARY
echo "NOT EXECUTED: UVM simulation (no UVM-capable simulator), OpenLane/LibreLane floorplan->GDSII, OpenSTA signoff" | tee -a $SUMMARY
echo "APB UART RESULT: $pass passed, $fail failed" | tee -a $SUMMARY
[ $fail -eq 0 ]
