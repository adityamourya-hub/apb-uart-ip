# ASIC flow — apb_uart on SkyWater SKY130

## What ran, what didn't

| Stage | Status | Tool | Output |
|---|---|---|---|
| 1. RTL elaboration | done | Yosys 0.33 (`hierarchy -check`) | `results/asic/elaboration_stat.txt` |
| 2. Logic synthesis | done | Yosys + ABC, `sky130_fd_sc_hd__tt_025C_1v80` | `results/asic/apb_uart.sky130hd.v`, `synth_stat_sky130.txt`, `yosys_sky130.log` |
| (extra) gate-level simulation | done | Icarus + cell models generated from the Liberty | `results/logs/smoke_gls_sky130.log` |
| 3. Floorplanning | not run | OpenROAD (via LibreLane) | — |
| 4. Power planning (PDN) | not run | OpenROAD `pdngen` | — |
| 5. Placement | not run | OpenROAD `gpl` / `dpl` | — |
| 6. Clock-tree synthesis | not run | OpenROAD TritonCTS | — |
| 7. Routing | not run | OpenROAD FastRoute / TritonRoute | — |
| 8. Static timing analysis | not run (ABC pre-layout estimate only) | OpenSTA | — |
| 9. Final layout, DRC, LVS | not run | Magic, KLayout, Netgen | — |
| 10. GDSII export | not run | Magic / KLayout | — |

Stages 3–10 didn't run because the OpenLane/LibreLane container couldn't be
pulled (Docker Hub blocked by the network policy). OpenROAD and OpenSTA
aren't packaged for Ubuntu, building them from source wasn't allowed in this
session, and `volare` couldn't reach the GitHub API. Everything needed to
run them is in `openlane/` and `scripts/run_openlane.sh`.

## Synthesis (executed)

- **Library:** SKY130 HD standard cells, TT corner (25 °C, 1.80 V), from
  OpenROAD-flow-scripts `flow/platforms/sky130hd` (fetched by
  `scripts/fetch_deps.sh`).
- **Don't-use cells:** the platform's `DONT_USE_CELLS` list and all
  `lpflow_*` power-management cells are stripped from the Liberty before
  mapping (`scripts/trim_liberty.py`), same as OpenLane/ORFS do. Without
  this, ABC picked `lpflow_isobufsrc` isolation cells — fine for a
  power-managed design, wrong for this one.
- **Script:** `read_liberty -lib` (cell blackboxes so `check` sees pin
  directions), `synth -flatten`, `dfflibmap`, then timing-driven
  `abc -D 20000` with `buffer / upsize / dnsize`. A `stime -p` timing report
  follows, then `hilomap` to `conb_1`, `check -assert` (0 problems) and
  `stat -liberty`.

| Metric | Value |
|---|---|
| Cells | 1,465 |
| Cell area | 18,452.7 µm² |
| Flip-flops | 428 (`dfxtp_1` 288: FIFO storage; `dfrtp_1` 124: reset-to-0; `dfstp_2` 16: reset-to-1) |
| Combinational | 1,037 (largest: `mux2_2` × 341, `mux4_2` × 84 — the FIFO read muxes) |
| ABC `stime` worst combinational path | 3.26 ns (no wire load) |

`docs/figures/p3_sky130_area.png` groups area by cell function, with areas
read from the Liberty. Flip-flops take 50 % and muxes 32 % — both dominated
by the two 16-entry flip-flop FIFOs.

**Gate-level sim.** Functional models of the 57 cell types in the netlist
are generated from the Liberty `function`/`ff` groups (`read_liberty` →
`write_verilog`). The full smoke suite then runs on the netlist with `-DGLS`
and passes. That proves synthesis preserved behaviour; it's zero-delay and
tells you nothing about timing.

## Clock constraint derivation

| Consideration | Value |
|---|---|
| Functional minimum | 16 × 115200 = 1.843 MHz |
| Chosen PCLK | 50 MHz (20 ns), a typical APB peripheral clock; BAUD_DIV 27 → 115,741 baud (+0.47 %) |
| Pre-layout logic depth | 3.26 ns worst combinational path (ABC, TT) |
| Margin left for | clock-to-Q (~0.35 ns), setup (~0.1 ns), wire RC after routing, CTS skew, SS corner (~1.5–2× slower), clock uncertainty 0.25 ns |

20 ns is deliberately conservative for a peripheral. Something tighter, say
10 ns, looks plausible from the ABC estimate — but you'd have to confirm it
with post-route OpenSTA.

## Running the full flow (LibreLane is the maintained successor of OpenLane 2)

```bash
# Option A (recommended upstream): Nix
curl -L https://nixos.org/nix/install | sh
git clone https://github.com/librelane/librelane ~/librelane
nix-shell --pure ~/librelane/shell.nix
scripts/run_openlane.sh

# Option B: Docker
python3 -m pip install librelane
DOCKER=1 scripts/run_openlane.sh          # PDK fetched automatically with ciel into ~/.ciel

# Metrics after the run
python3 scripts/collect_openlane_metrics.py openlane/runs/<tag> results/asic/openlane_metrics.md
```

`openlane/config.json`: `CLOCK_PERIOD 20`, `FP_CORE_UTIL 40 %`,
`PL_TARGET_DENSITY_PCT 50`, `RT_MAX_LAYER met4`, antenna repair and
heuristic diodes on, the SDC from `constraints/apb_uart.sdc`, and pin order
from `openlane/pin_order.cfg` (APB on the west, serial pins on the east).
For classic OpenLane 1 (`flow.tcl`), rename `IO_PIN_ORDER_CFG` to
`FP_PIN_ORDER_CFG` and `PL_TARGET_DENSITY_PCT` to `PL_TARGET_DENSITY`
(0.50).

## What to report after a successful run

Cell area, sequential and combinational counts, setup and hold WNS/TNS,
setup/hold violation counts, signal-metal / wire length, Magic and KLayout
DRC counts, LVS result, antenna violations and power. All of it comes out of
`final/metrics.json` via `collect_openlane_metrics.py`. **None of it is
reported here, because the run never happened.**
