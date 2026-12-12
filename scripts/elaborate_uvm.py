#!/usr/bin/env python3
"""
elaborate_uvm.py -- compile + elaborate the UVM environment with slang
(IEEE 1800-2017 front end, via the `pyslang` package) against the real
Accellera uvm-core library (IEEE 1800.2).

This proves : every UVM class, sequence, test, interface, SVA bind and the
              DUT parse, type-check and elaborate into one hierarchy with
              zero errors (the same front-end checks a simulator does).
This does NOT : simulate. Running the UVM tests needs a UVM-capable
              simulator (Questa, Xcelium, VCS, Vivado xsim) -- see
              uvm/sim/Makefile.

Usage: python3 scripts/elaborate_uvm.py [--uvm-home DIR] [--define APB_WAIT_STATES=2]
Writes results/uvm_elaboration.log and prints "TEST uvm_elaboration: PASS|FAIL".
"""
import argparse
import os
import sys

from pyslang.driver import CommandLineOptions, Driver

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def find_uvm(explicit):
    cands = [explicit, os.environ.get("UVM_HOME"),
             os.path.join(HERE, "third_party", "uvm-core"),
             os.path.join(HERE, "..", "third_party", "uvm-core")]
    for c in cands:
        if c and os.path.isfile(os.path.join(c, "src", "uvm_pkg.sv")):
            return os.path.abspath(c)
    sys.exit("uvm-core not found: run scripts/fetch_deps.sh or set UVM_HOME")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--uvm-home")
    ap.add_argument("--define", action="append", default=[])
    a = ap.parse_args()
    uvm = find_uvm(a.uvm_home)
    u = os.path.join(HERE, "uvm")
    files = [os.path.join(uvm, "src", "uvm_pkg.sv"),
             os.path.join(HERE, "rtl", "uart_core.sv"),
             os.path.join(HERE, "apb", "apb_uart.sv"),
             os.path.join(u, "tb", "apb_if.sv"), os.path.join(u, "tb", "uart_if.sv"),
             os.path.join(u, "sva", "apb_uart_sva.sv"),
             os.path.join(u, "env", "uart_env_pkg.sv"),
             os.path.join(u, "tb", "tb_top.sv")]
    incs = [os.path.join(uvm, "src"), os.path.join(u, "env"), os.path.join(u, "seq"),
            os.path.join(u, "tests")]
    cmd = ["slang", "--top", "tb_top", "--timescale", "1ns/1ps"]
    cmd += [f"-I{i}" for i in incs] + [f"-D{d}" for d in a.define] + files
    d = Driver()
    d.addStandardArgs()
    if not d.parseCommandLine(" ".join(cmd), CommandLineOptions()) or not d.processOptions():
        print("TEST uvm_elaboration: FAIL (bad options)")
        return 1
    ok = d.parseAllSources()
    comp = d.createCompilation()
    diags = comp.getAllDiagnostics()
    errs = [x for x in diags if x.isError()]
    report = d.diagEngine.reportAll(d.sourceManager, diags) if diags else ""
    n_classes = 0
    for t in d.syntaxTrees:
        n_classes += str(t.root).count("endclass")
    os.makedirs(os.path.join(HERE, "results"), exist_ok=True)
    log = os.path.join(HERE, "results", "uvm_elaboration.log")
    with open(log, "w") as f:
        f.write(f"slang (pyslang) elaboration of tb_top with UVM from {uvm}\n")
        f.write(f"defines: {a.define}\n")
        f.write(f"source files: {len(files)} (+ includes), diagnostics: {len(diags)}, errors: {len(errs)}\n\n")
        f.write(report)
    print(f"slang: parsed={'ok' if ok else 'errors'} diagnostics={len(diags)} errors={len(errs)} (log: {log})")
    if report:
        print("\n".join(report.splitlines()[:60]))
    verdict = ok and not errs
    print(f"TEST uvm_elaboration{' ' + ','.join(a.define) if a.define else ''}: {'PASS' if verdict else 'FAIL'}")
    return 0 if verdict else 1


if __name__ == "__main__":
    sys.exit(main())
