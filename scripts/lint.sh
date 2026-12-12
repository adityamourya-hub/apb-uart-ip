#!/usr/bin/env bash
# Verilator -Wall lint of the synthesizable UART RTL (waivers: scripts/verilator_lint.vlt)
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p results
if verilator --lint-only -Wall scripts/verilator_lint.vlt --top-module apb_uart rtl/uart_core.sv apb/apb_uart.sv > results/lint_apb_uart.log 2>&1; then
  echo "LINT PASS  apb_uart"; else echo "LINT FAIL  apb_uart (see results/lint_apb_uart.log)"; exit 1; fi
