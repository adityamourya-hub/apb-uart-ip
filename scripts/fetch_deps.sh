#!/usr/bin/env bash
# Fetch Accellera uvm-core (Apache-2.0) and the SKY130 HD platform files
# (Liberty/LEF/GDS from OpenROAD-flow-scripts, Apache-2.0) into third_party/.
# Only plain `git clone` over HTTPS is needed.
set -euo pipefail
cd "$(dirname "$0")/.."
UVM_REV=78c06547a2a0a29b3dc9dcafae62b75b2ff61544
mkdir -p third_party && cd third_party
[ -d uvm-core/.git ] || git clone -q https://github.com/accellera-official/uvm-core.git uvm-core
git -C uvm-core fetch -q --depth 1 origin $UVM_REV 2>/dev/null || true
git -C uvm-core checkout -q $UVM_REV
if [ ! -d orfs/.git ]; then
  git clone -q --depth 1 --filter=blob:none --sparse https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts.git orfs
  git -C orfs sparse-checkout set flow/platforms/sky130hd
fi
ln -sfn orfs/flow/platforms/sky130hd sky130hd
echo "uvm-core @ $(git -C uvm-core rev-parse --short HEAD); sky130hd @ orfs $(git -C orfs rev-parse --short HEAD)"
ls sky130hd/lib/sky130_fd_sc_hd__tt_025C_1v80.lib
