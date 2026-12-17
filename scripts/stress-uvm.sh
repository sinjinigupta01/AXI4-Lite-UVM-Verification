#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

image=verilator/verilator:v5.054@sha256:da7845c38c2ab84133661a1b1e2d717d028fe0bc629cc06c77bb80571e610448
uvm_revision=78c06547a2a0a29b3dc9dcafae62b75b2ff61544
mkdir -p build/logs
if [[ ! -d build/uvm/.git ]]; then
  git clone --depth 1 --branch 2020.3.1 https://github.com/accellera-official/uvm-core.git build/uvm
fi
if [[ "$(git -C build/uvm rev-parse HEAD)" != "$uvm_revision" ]]; then
  printf 'Unexpected Accellera UVM revision in build/uvm\n' >&2
  exit 1
fi

container=(docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/src" -w /src)
"${container[@]}" -e CCACHE_DIR=/src/build/ccache "$image" --binary --timing --assert \
  -j 3 --top-module stress_top --Mdir build/uvm_stress --timescale 1ns/1ps -Wno-fatal \
  +define+UVM_NO_DPI +define+WITH_UVM +incdir+build/uvm/src build/uvm/src/uvm_pkg.sv \
  rtl/axi_lite_peripheral.sv tb/stress_top.sv
# Replay the reference seeds.
for seed in 1 17 101; do
  log=build/logs/stress_$seed.log
  "${container[@]}" --entrypoint /src/build/uvm_stress/Vstress_top "$image" \
    "+verilator+seed+$seed" "+CASE=$seed" | tee "$log"
  grep -q "STRESS_PASS $seed 1024 1024" "$log"
  for type in ERROR FATAL; do
    grep -Eq "UVM_$type[[:space:]]*:[[:space:]]*0[[:space:]]*$" "$log"
  done
done
