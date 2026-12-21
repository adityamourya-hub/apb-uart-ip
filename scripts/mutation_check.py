#!/usr/bin/env python3
"""mutation_check.py -- fault injection against the executable UART smoke suite.
Each mutant plants one bug into a scratch copy of the RTL and the smoke
testbench has to FAIL on it. Run from the project root:
  python3 scripts/mutation_check.py"""
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MUTANTS = [
    ("U1 TX parity polarity inverted", "rtl/uart_core.sv",
     "txd <= par ^ sh[0] ^ par_odd_q;", "txd <= ~(par ^ sh[0] ^ par_odd_q);"),
    ("U2 RX stop-bit (framing) check removed", "rtl/uart_core.sv",
     "out_frame_err  <= !maj;", "out_frame_err  <= 1'b0;"),
    ("U3 RX false-start rejection removed", "rtl/uart_core.sv",
     "if (decide && maj) st <= R_IDLE;", "if (1'b0) st <= R_IDLE;"),
    ("U4 RX samples one bit early (tick 3 vote)", "rtl/uart_core.sv",
     "wire        decide = tick && (tcnt == 4'd10);", "wire        decide = tick && (tcnt == 4'd3);"),
    ("U5 RX FIFO overrun not flagged", "apb/apb_uart.sv",
     "if (rx_valid && rxf_full)           err_overrun <= 1'b1;", "if (1'b0)           err_overrun <= 1'b1;"),
    ("U6 PSLVERR missing for unmapped addresses", "apb/apb_uart.sv",
     "assign PSLVERR = xfer && (!mapped ||", "assign PSLVERR = xfer && (1'b0 ||"),
    ("U7 W1C clears all error bits", "apb/apb_uart.sv",
     "if (PWDATA[9])  err_parity  <= 1'b0;", "err_parity  <= 1'b0;"),
    ("U8 second stop bit ignored", "rtl/uart_core.sv",
     "if (stop2_q && !second_stop) second_stop <= 1'b1;", "if (1'b0) second_stop <= 1'b1;"),
]


def run(rtl_root):
    with tempfile.TemporaryDirectory() as b:
        vvp = os.path.join(b, "s.vvp")
        c = subprocess.run(["iverilog", "-g2012", "-o", vvp, os.path.join(ROOT, "simulation/tb_apb_uart_smoke.sv"),
                            os.path.join(rtl_root, "rtl/uart_core.sv"), os.path.join(rtl_root, "apb/apb_uart.sv")],
                           capture_output=True, text=True)
        if c.returncode:
            return "COMPILE_ERROR", c.stderr[-300:]
        r = subprocess.run(["vvp", "-n", vvp, "+fail_fast"], capture_output=True, text=True, timeout=900)
        first = next((ln for ln in r.stdout.splitlines() if ln.startswith("FAIL")), "")
        if first:
            return "FAIL", first
        if r.returncode == 0 and any(line.startswith("TEST tb_apb_uart_smoke") and
                                     line.endswith(": PASS") for line in r.stdout.splitlines()):
            return "PASS", ""
        return "RUN_ERROR", r.stderr[-300:] or r.stdout[-300:]


def main():
    lines = ["mutation (fault-injection) report", "=" * 64]
    v, _ = run(ROOT)
    lines.append(f"baseline (unmutated RTL): {v}")
    if v != "PASS":
        print("\n".join(lines)); return 1
    killed = 0
    for name, f, a, b in MUTANTS:
        with tempfile.TemporaryDirectory() as d:
            for sub in ("rtl", "apb"):
                shutil.copytree(os.path.join(ROOT, sub), os.path.join(d, sub))
            p = os.path.join(d, f); s = open(p).read()
            if a not in s:
                lines.append(f"{name}: PATTERN NOT FOUND"); continue
            open(p, "w").write(s.replace(a, b, 1))
            v, first = run(d)
        k = v == "FAIL"; killed += k
        lines.append(f"{name:<46} -> {'KILLED' if k else ('SURVIVED' if v == 'PASS' else v)}")
        if first: lines.append(f"      first failure: {first[:140]}")
    lines += ["=" * 64, f"mutants killed: {killed}/{len(MUTANTS)}"]
    txt = "\n".join(lines); print(txt)
    open(os.path.join(ROOT, "results/mutation_report.txt"), "w").write(txt + "\n")
    return 0 if killed == len(MUTANTS) else 1


if __name__ == "__main__":
    sys.exit(main())
