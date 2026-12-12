#!/usr/bin/env python3
"""
make_figures.py -- regenerate the README figures from real outputs.

  docs/figures/p3_architecture.png  APB UART block diagram
  docs/figures/p3_uvm_tb.png        UVM environment topology
  docs/figures/p3_apb_write.png     waveform: APB3 write (setup + access phase) -> TXDATA
  docs/figures/p3_uart_frame.png    waveform: resulting 8-N-1 frame on txd, bit-annotated
  docs/figures/p3_sky130_area.png   SKY130 HD cell-area breakdown of the synthesized netlist
Needs Icarus (runs the smoke test for the VCD) and results/asic from
scripts/yosys_sky130.sh. Run from the project root:
  python3 scripts/make_figures.py
"""
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
for cand in (os.path.join(ROOT, "scripts"), os.path.join(ROOT, "..", "common", "scripts")):
    if os.path.isfile(os.path.join(cand, "figlib.py")):
        sys.path.insert(0, cand)
import figlib as fl  # noqa: E402
from figlib import AQUA, BLUE, GRID, ORANGE, TEXT, TEXT2, plt  # noqa: E402

FIG = os.path.join(ROOT, "docs", "figures")


def fig_architecture():
    d = fl.Diagram(13, 5.4, "APB3 UART peripheral (apb_uart)")
    d.region(2, 4, 30, 44, "APB3 slave + registers", BLUE)
    d.region(36, 4, 92, 44, "UART datapath (16x oversampling)", AQUA)
    d.box("apb", 4, 30, 26, 12, "APB3 interface", "PSEL PENABLE PWRITE PADDR\nPWDATA PRDATA PREADY PSLVERR", BLUE, fs=9)
    d.box("regs", 4, 9, 26, 15, "register file", "CTRL STATUS BAUD_DIV TXDATA\nRXDATA INT_EN INT_STATUS ID", BLUE, fs=9)
    d.box("txf", 40, 31, 18, 10, "TX FIFO", "16 x 8", ORANGE)
    d.box("tx", 64, 31, 20, 10, "uart_tx", "start/data/parity/stop", AQUA)
    d.box("baud", 64, 18, 20, 8, "uart_baud_gen", "tick = PCLK / DIV")
    d.box("rxf", 40, 7, 18, 10, "RX FIFO", "16 x {pe,fe,data}", ORANGE)
    d.box("rx", 64, 7, 20, 10, "uart_rx", "sync, vote, parity, stop", AQUA)
    d.box("sync", 90, 7, 14, 10, "2-flop sync", "async rxd", ORANGE)
    d.box("lb", 90, 31, 14, 10, "loopback", "mux")
    d.box("pins", 110, 18, 16, 14, "pins", "txd  rxd  irq")
    d.arrow("apb", "regs", sa="b", sb="t", style="<|-|>")
    d.arrow("regs", "txf", "TXDATA push", sa="r", sb="l", fa=0.8, lpos=0.5)
    d.arrow("txf", "tx", "pop")
    d.arrow("tx", "lb", "txd_int")
    d.arrow("lb", "pins", "txd", sa="r", sb="t", fb=0.3, rad=-0.2)
    d.arrow("pins", "sync", "rxd", sa="b", sb="r", fa=0.3, rad=-0.2)
    d.arrow("sync", "rx", sa="l", sb="r")
    d.arrow("rx", "rxf", "push", sa="l", sb="r")
    d.arrow("rxf", "regs", "RXDATA pop", sa="l", sb="r", fb=0.2, lpos=0.5)
    d.arrow("baud", "tx", sa="t", sb="b", fb=0.5)
    d.arrow("baud", "rx", sa="b", sb="t", fb=0.5)
    d.arrow("lb", "rx", "LOOPBACK", sa="b", sb="t", fb=0.85, color=TEXT2, ls="--", lpos=0.3, loff=(4, 0))
    d.text(4, 50, "Errors: framing (stop=0), parity, RX overrun, TX overflow -> sticky W1C bits + irq; "
                  "bad addresses / RO writes -> PSLVERR.", fontsize=8)
    d.save(os.path.join(FIG, "p3_architecture.png"))


def fig_uvm():
    d = fl.Diagram(13, 6.4, "UVM verification environment (uvm/) -- compiled & elaborated with slang + uvm-core")
    d.region(2, 22, 124, 40, "uvm_test_top : uart_*_test  ->  uart_env", BLUE)
    d.box("vsqr", 5, 48, 24, 9, "uart_vsequencer", "virtual sequences (11 tests)", BLUE, fs=8.5)
    d.box("ral", 33, 48, 26, 9, "uart_reg_block (RAL)", "adapter + predictor", BLUE, fs=8.5)
    d.box("sb", 63, 48, 26, 9, "uart_scoreboard", "TX/RX + FIFO occupancy model", ORANGE, fs=8.5)
    d.box("cov", 93, 48, 30, 9, "uart_coverage", "reg / config / status / frame CGs", ORANGE, fs=8.5)
    d.region(5, 25, 52, 19, "apb_agent (active)", "gray")
    d.box("asq", 7, 27, 14, 10, "sequencer", None, fs=8)
    d.box("adr", 23, 27, 14, 10, "driver", None, fs=8)
    d.box("amo", 39, 27, 16, 10, "monitor", None, fs=8)
    d.region(71, 25, 52, 19, "uart_agent (active)", "gray")
    d.box("usq", 73, 27, 14, 10, "sequencer", None, fs=8)
    d.box("udr", 89, 27, 14, 10, "driver (rxd)", None, fs=8)
    d.box("umo", 105, 27, 16, 10, "monitor (txd+rxd)", None, fs=8)
    d.box("apbif", 14, 9, 30, 8, "apb_if + SVA", "clocking blocks, 6 protocol props", AQUA, fs=8.5)
    d.box("dut", 52, 6, 26, 12, "DUT: apb_uart", "+ bound apb_uart_sva (8 props)", AQUA, fs=9)
    d.box("uif", 86, 9, 30, 8, "uart_if + SVA", "rxd, txd, irq", AQUA, fs=8.5)
    d.arrow("asq", "adr"); d.arrow("usq", "udr")
    d.arrow("adr", "apbif", sa="b", sb="t", fb=0.55)
    d.arrow("apbif", "amo", sa="t", sb="b", fa=0.85, fb=0.5, style="-|>")
    d.arrow("udr", "uif", sa="b", sb="t", fb=0.45)
    d.arrow("uif", "umo", sa="t", sb="b", fa=0.85, fb=0.5)
    d.arrow("apbif", "dut", style="<|-|>"); d.arrow("dut", "uif", style="<|-|>")
    d.arrow("amo", "sb", "ap", sa="t", sb="b", fb=0.2, color=ORANGE)
    d.arrow("umo", "sb", "ap_tx / ap_rx", sa="t", sb="b", fa=0.3, fb=0.8, color=ORANGE, lpos=0.4)
    d.arrow("amo", "cov", sa="t", sb="b", fa=0.7, fb=0.3, color=ORANGE, rad=-0.15)
    d.arrow("amo", "ral", "predict", sa="t", sb="b", fa=0.3, fb=0.6, color=TEXT2)
    d.arrow("vsqr", "asq", sa="b", sb="t", fa=0.4, color=BLUE)
    d.arrow("vsqr", "usq", sa="b", sb="t", fa=0.8, color=BLUE, rad=0.1)
    d.save(os.path.join(FIG, "p3_uvm_tb.png"))


def fig_waves():
    os.makedirs(os.path.join(ROOT, "simulation/build"), exist_ok=True)
    subprocess.run(["iverilog", "-g2012", "-o", "simulation/build/smoke_fig.vvp", "simulation/tb_apb_uart_smoke.sv",
                    "rtl/uart_core.sv", "apb/apb_uart.sv"], cwd=ROOT, check=True, stderr=subprocess.DEVNULL)
    subprocess.run(["vvp", "-n", "simulation/build/smoke_fig.vvp", "+VCD_TEST=3"], cwd=ROOT, check=True,
                   stdout=subprocess.DEVNULL)
    sigs = ["PCLK", "PSEL", "PENABLE", "PWRITE", "PADDR", "PWDATA", "PREADY", "PSLVERR", "txd",
            "dut.tx_push", "dut.u_tx.st", "dut.txf_level", "dut.tick"]
    data, ts = fl.parse_vcd(os.path.join(ROOT, "simulation/uart_test.vcd"), sigs)
    # first APB write to TXDATA (0x00C) with data 0x31 -> frame of interest
    tw = next(t for t, v in data["PWDATA"] if int(v, 2) == 0x31)
    fmt = lambda k, v: f"0x{v:03x}" if k == "PADDR" else (f"0x{v:02x}" if k == "PWDATA" else str(v))
    fl.plot_waves(data, ts, [("PCLK", "PCLK", "bit"), ("PSEL", "PSEL", "bit"), ("PENABLE", "PENABLE", "bit"),
                             ("PWRITE", "PWRITE", "bit"), ("PADDR", "PADDR", "bus"), ("PWDATA", "PWDATA", "bus"),
                             ("PREADY", "PREADY", "bit"), ("PSLVERR", "PSLVERR", "bit"),
                             ("dut.tx_push", "TX FIFO push", "bit"), ("dut.txf_level", "TX FIFO level", "bus")],
                  tw - int(30e-9 / ts), tw + int(110e-9 / ts), os.path.join(FIG, "p3_apb_write.png"),
                  "APB3 write of 0x31 to TXDATA: SETUP cycle, ACCESS cycle, FIFO push on the completing edge",
                  unit="ns", fmt=fmt, height=0.5,
                  notes=[(30, "SETUP"), (50, "ACCESS")])
    # the frame carrying 0x31 starts at the first txd falling edge after the write
    tf = next(t for t, v in data["txd"] if t > tw and v == "0")
    bit_ns = 16 * 4 * 20.0
    bits = ["start"] + [f"d{i}={(0x31 >> i) & 1}" for i in range(8)] + ["stop"]
    notes = [(i * bit_ns + 40, b) for i, b in enumerate(bits)]
    fl.plot_waves(data, ts, [("txd", "txd (serial out)", "bit"), ("dut.u_tx.st", "uart_tx state", "bus"),
                             ("dut.txf_level", "TX FIFO level", "bus")],
                  tf - int(400e-9 / ts), tf + int((10 * bit_ns + 400) * 1e-9 / ts), os.path.join(FIG, "p3_uart_frame.png"),
                  "8-N-1 frame for 0x31 on txd (BAUD_DIV=4 -> 1.28 us/bit), LSB first -- from RTL simulation",
                  unit="ns", height=0.9, notes=[(400 + x, t) for x, t in notes],
                  fmt=lambda k, v: ["IDLE", "START", "DATA", "PARITY", "STOP"][v] if k == "dut.u_tx.st" and v < 5 else str(v))


def fig_area():
    stat = open(os.path.join(ROOT, "results/asic/synth_stat_sky130.txt")).read()
    counts = {m.group(1): int(m.group(2)) for m in re.finditer(r"(sky130_fd_sc_hd__\w+)\s+(\d+)", stat)}
    lib = None
    for d in ("third_party/sky130hd", "../third_party/sky130hd"):
        p = os.path.join(ROOT, d, "lib", "sky130_fd_sc_hd__tt_025C_1v80.lib")
        if os.path.isfile(p):
            lib = open(p).read()
    area = {}
    for c in counts:                       # 'area' follows nested groups inside each cell
        i = re.search(r'cell\s*\(\s*"?' + c + r'"?\s*\)\s*\{', lib).end()
        area[c] = float(re.compile(r"\barea\s*:\s*([0-9.]+)").search(lib, i).group(1))
    groups = {"flip-flops (FIFO storage + control)": r"__df", "multiplexers": r"__mux", "buffers / clock buffers": r"__(clk)?buf",
              "AOI/OAI complex gates": r"__[ao]\d", "NAND/NOR/AND/OR": r"__(n?and|n?or)\d", "XOR/XNOR/MAJ/INV/tie": r"__(x|maj|inv|clkinv|conb)"}
    tot = {g: 0.0 for g in groups}
    for c, n in counts.items():
        for g, pat in groups.items():
            if re.search(pat, c):
                tot[g] += n * area[c]
                break
    total = float(re.search(r"Chip area for module .*?apb_uart.*?: ([0-9.]+)", stat).group(1))
    names = list(tot)[::-1]
    vals = [tot[n] for n in names]
    fig, ax = plt.subplots(figsize=(8.5, 3.2))
    ax.barh(names, vals, color=BLUE, height=0.55)
    for i, v in enumerate(vals):
        ax.text(v + total * 0.01, i, f"{v:,.0f} um2 ({100 * v / total:.0f} %)", va="center", fontsize=8.5, color=TEXT)
    ax.set_xlim(0, max(vals) * 1.45)
    ax.set_xlabel("cell area (um^2), SKY130 HD TT 25C 1.80V")
    ax.grid(axis="x", color=GRID, lw=0.6)
    ax.set_axisbelow(True)
    nseq = sum(n for c, n in counts.items() if "__df" in c)
    ax.set_title(f"apb_uart after Yosys+ABC synthesis: {sum(counts.values())} cells, {total:,.0f} um2, "
                 f"{nseq} flip-flops (pre-layout)", loc="left", fontsize=10.5)
    fig.tight_layout()
    fig.savefig(os.path.join(FIG, "p3_sky130_area.png"), bbox_inches="tight")
    plt.close(fig)


def main():
    os.makedirs(FIG, exist_ok=True)
    fig_architecture(); fig_uvm(); fig_waves(); fig_area()
    print("figures:", ", ".join(sorted(os.listdir(FIG))))


if __name__ == "__main__":
    main()
