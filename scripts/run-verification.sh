#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

mode=${1:-all}
seed_override=${2:-}
case "$mode" in
  smoke|regression|random|negative|duplex|ral|all) ;;
  *) printf 'Usage: %s [smoke|regression|random|negative|duplex|ral|all] [seed]\n' "$0" >&2; exit 2 ;;
esac
if [[ $# -gt 2 || ( -n "$seed_override" && ! "$seed_override" =~ ^[1-9][0-9]{0,8}$ ) ||
      ( -n "$seed_override" && "$mode" == ral ) ]]; then
  printf 'Seed must be 1-999999999 (non-RAL modes)\n' >&2
  exit 2
fi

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
# Install the constraint solver.
if [[ "$mode" == random || "$mode" == all ]]; then
  docker build --build-arg BASE_IMAGE="$image" -t axi-uvm-verilator-z3:5.054 - <<'DOCKERFILE'
ARG BASE_IMAGE
FROM ${BASE_IMAGE}
USER root
RUN apt-get update && apt-get install -y --no-install-recommends z3 && rm -rf /var/lib/apt/lists/*
DOCKERFILE
  image=axi-uvm-verilator-z3:5.054
  "${container[@]}" --entrypoint z3 "$image" --version | tee build/logs/solver.log
fi

# Isolate the RAL build.
if [[ "$mode" == ral ]]; then
  rm -f build/logs/ral.dat build/logs/ral_counter.dat
  "${container[@]}" -e CCACHE_DIR=/src/build/ccache \
    "$image" --binary --timing --assert --coverage -j "${BUILD_JOBS:-2}" \
    --top-module tb_ral --Mdir build/ral --timescale 1ns/1ps -Wno-fatal \
    +define+UVM_NO_DPI +incdir+build/uvm/src build/uvm/src/uvm_pkg.sv \
    tb/axi_lite_if.sv rtl/axi_lite_peripheral.sv tb/axi_lite_pkg.sv \
    tb/axi_ral_pkg.sv tb/tb_ral.sv 2>&1 | tee build/logs/ral_compile.log
  "${container[@]}" --entrypoint /src/build/ral/Vtb_ral "$image" \
    +UVM_TESTNAME=axi_ral_test +verilator+coverage+file+build/logs/ral.dat 2>&1 | tee build/logs/ral.log
  grep -Eq 'UVM_ERROR[[:space:]]*:[[:space:]]*0[[:space:]]*$' build/logs/ral.log
  grep -Eq 'UVM_FATAL[[:space:]]*:[[:space:]]*0[[:space:]]*$' build/logs/ral.log
  grep -Fq '[RAL_PASS]' build/logs/ral.log
  "${container[@]}" --entrypoint /src/build/ral/Vtb_ral "$image" \
    +UVM_TESTNAME=axi_counter_rollover_test +verilator+coverage+file+build/logs/ral_counter.dat 2>&1 | tee build/logs/ral_counter.log
  grep -Eq 'UVM_ERROR[[:space:]]*:[[:space:]]*0[[:space:]]*$' build/logs/ral_counter.log
  grep -Eq 'UVM_FATAL[[:space:]]*:[[:space:]]*0[[:space:]]*$' build/logs/ral_counter.log
  grep -Fq '[COUNTER_PASS] rise=ffffffff fall=ffffffff steps=34' build/logs/ral_counter.log
  test -s build/logs/ral.dat
  test -s build/logs/ral_counter.dat
  exit 0
fi

"${container[@]}" -e CCACHE_DIR=/src/build/ccache \
  "$image" --binary --timing --assert --coverage -j "${BUILD_JOBS:-2}" \
  --top-module tb_top --Mdir build/obj --timescale 1ns/1ps -Wno-fatal \
  +define+UVM_NO_DPI +incdir+build/uvm/src build/uvm/src/uvm_pkg.sv \
  tb/axi_lite_if.sv rtl/axi_lite_regs.sv tb/axi_lite_pkg.sv \
  tb/uvm/axi_duplex_pkg.sv tb/tb_top.sv \
  2>&1 | tee build/logs/compile.log

coverage_files=()

run_test() {
  local test=$1 seed=$2 reads=$3 writes=$4 expected_errors=${5:-0} suffix=${6:-}
  local prefix="build/logs/${test}_${seed}${suffix}"
  local count=$((reads + writes))
  rm -f "${prefix}.dat" "${prefix}.stimulus"
  printf 'SEED: %s TEST: %s\n' "$seed" "$test" | tee "${prefix}.log"
  "${container[@]}" --entrypoint /src/build/obj/Vtb_top "$image" \
    "+UVM_TESTNAME=$test" "+verilator+seed+$seed" "+verilator+coverage+file+${prefix}.dat" \
    2>&1 | tee -a "${prefix}.log"
  grep -Eq "UVM_ERROR[[:space:]]*:[[:space:]]*$expected_errors[[:space:]]*$" "${prefix}.log"
  grep -Eq 'UVM_FATAL[[:space:]]*:[[:space:]]*0[[:space:]]*$' "${prefix}.log"
  grep -Fq "[CHECKED] Checked $reads reads and $writes writes" "${prefix}.log"
  grep -Fxq "INTENT_MATCH: $((count - expected_errors))/$count" "${prefix}.log"
  grep '^STIMULUS:' "${prefix}.log" > "${prefix}.stimulus"
  test "$(wc -l < "${prefix}.stimulus")" -eq "$count"
  test -s "${prefix}.dat"
  if [[ "$expected_errors" == 0 && -z "$suffix" ]]; then
    coverage_files+=("${prefix}.dat")
  fi
  if [[ "$test" == axi_regression_test || "$test" == axi_random_regression_test ]]; then
    grep -Fxq 'COVERAGE_TARGETS: 40/40' "${prefix}.log"
  fi
  if [[ "$test" == axi_random_regression_test ]]; then
    grep -Fq '[RANDOM_PASS] 128 randomized write/read pairs completed' "${prefix}.log"
  fi
  if [[ "$expected_errors" != 0 ]]; then
    grep -Fxq 'INJECTED: write data bit 0' "${prefix}.log"
    grep -Eq '^UVM_ERROR.*\[AXI_INTENT\].*expected write=' "${prefix}.log"
    printf 'NEGATIVE_PASS: detected physical write corruption\n' | tee -a "${prefix}.log"
  fi
}

seeds=(1 17 101)
if [[ -n "$seed_override" ]]; then
  seeds=("$seed_override")
fi

if [[ "$mode" == smoke || "$mode" == all ]]; then
  run_test axi_smoke_test "${seeds[0]}" 2 1
fi
if [[ "$mode" == regression || "$mode" == all ]]; then
  for seed in "${seeds[@]}"; do
    run_test axi_regression_test "$seed" 96 90
  done
fi
if [[ "$mode" == random || "$mode" == all ]]; then
  for seed in "${seeds[@]}"; do
    run_test axi_random_regression_test "$seed" 224 218
  done
  # Compare exact seeded requests.
  seed=${seeds[0]}
  run_test axi_random_regression_test "$seed" 224 218 0 _replay
  cmp "build/logs/axi_random_regression_test_${seed}.stimulus" \
      "build/logs/axi_random_regression_test_${seed}_replay.stimulus"
  printf 'REPLAY_PASS: seed=%s transactions=442\n' "$seed" | tee build/logs/replay.log
  for other in "${seeds[@]:1}"; do
    if cmp -s <(tail -n 256 "build/logs/axi_random_regression_test_${seed}.stimulus") \
              <(tail -n 256 "build/logs/axi_random_regression_test_${other}.stimulus"); then
      printf 'Random streams unexpectedly identical: %s %s\n' "$seed" "$other" >&2
      exit 1
    fi
  done
fi
if [[ "$mode" == negative || "$mode" == all ]]; then
  run_test axi_corrupt_write_test "${seeds[0]}" 2 1 1
fi

run_duplex() {
  local seed=$1 suffix=${2:-}
  local prefix="build/logs/axi_duplex_test_${seed}${suffix}"
  rm -f "${prefix}.dat" "${prefix}.stimulus"
  printf 'SEED: %s TEST: axi_duplex_test\n' "$seed" | tee "${prefix}.log"
  "${container[@]}" --entrypoint /src/build/obj/Vtb_top "$image" \
    +UVM_TESTNAME=axi_duplex_test "+verilator+seed+$seed" "+verilator+coverage+file+${prefix}.dat" \
    2>&1 | tee -a "${prefix}.log"
  grep -Eq 'UVM_ERROR[[:space:]]*:[[:space:]]*0[[:space:]]*$' "${prefix}.log"
  grep -Eq 'UVM_FATAL[[:space:]]*:[[:space:]]*0[[:space:]]*$' "${prefix}.log"
  grep -Fxq 'DUPLEX_TARGETS: 15/15 reset=3f blocked=111 collisions=111' "${prefix}.log"
  grep -Eq '^DUPLEX_PASS reads=121 writes=97 aborted_r=2 aborted_w=5 dual_cycles=[1-9][0-9]* changed_collisions=[1-9][0-9]* resets=6$' "${prefix}.log"
  grep '^DUPLEX_INTENT:' "${prefix}.log" > "${prefix}.stimulus"
  test "$(wc -l < "${prefix}.stimulus")" -eq 225
  test -s "${prefix}.dat"
  if [[ -z "$suffix" ]]; then
    coverage_files+=("${prefix}.dat")
  fi
}

if [[ "$mode" == duplex || "$mode" == all ]]; then
  for seed in "${seeds[@]}"; do
    run_duplex "$seed"
  done
  seed=${seeds[0]}
  run_duplex "$seed" _replay
  cmp "build/logs/axi_duplex_test_${seed}.stimulus" "build/logs/axi_duplex_test_${seed}_replay.stimulus"
  grep '^DUPLEX_PASS ' "build/logs/axi_duplex_test_${seed}.log" > build/logs/duplex_summary.txt
  grep '^DUPLEX_PASS ' "build/logs/axi_duplex_test_${seed}_replay.log" | cmp build/logs/duplex_summary.txt -
  printf 'DUPLEX_REPLAY_PASS: seed=%s requests=225\n' "$seed" | tee build/logs/duplex_replay.log
  for other in "${seeds[@]:1}"; do
    if cmp -s "build/logs/axi_duplex_test_${seed}.stimulus" "build/logs/axi_duplex_test_${other}.stimulus"; then
      printf 'Duplex streams unexpectedly identical: %s %s\n' "$seed" "$other" >&2
      exit 1
    fi
  done
fi

if [[ "$mode" == all ]]; then
  python3 scripts/rtl_coverage.py --enforce --output build/logs/rtl_coverage.json "${coverage_files[@]}" \
    | tee build/logs/rtl_coverage.log
elif [[ "$mode" == duplex ]]; then
  python3 scripts/rtl_coverage.py --output build/logs/rtl_coverage.json "${coverage_files[@]}" \
    | tee build/logs/rtl_coverage.log
fi
