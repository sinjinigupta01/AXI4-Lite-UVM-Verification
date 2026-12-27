#!/usr/bin/env bash
set -euo pipefail
mkdir -p build/logs
verilator --binary --assert --timing --coverage -j 3 --top stress_top \
  rtl/axi_lite_peripheral.sv tb/stress_top.sv
python3 scripts/test_stress.py
python3 scripts/stress.py | tee build/logs/stress-summary.log
# Compare both receiver implementations.
for i in 0 1; do
  verilator --binary --trace --assert --timing --timescale 1ns/1ps -DAXI_SPI \
    --top spi_loop -GRX_INDEXED=$i --Mdir obj_spi$i -j 3 \
    rtl/axi_spi.sv rtl/axi_lite_peripheral.sv build/spi/rtl/{reset_sync,spi_master}.sv tb/spi_loop.sv
  obj_spi$i/Vspi_loop +trace | tee build/logs/spi$i.log
  grep -q "SPI_PASS indexed=$i words=1024" build/logs/spi$i.log
  grep -qx "FIFO_PASS occupied reset and held read" build/logs/spi$i.log
  for mode in 0 1 2 3; do
    grep -qx "ECHO_PASS mode=$mode frames=8 simultaneous=4" "build/logs/spi$i.log"
  done
  mv spi.vcd build/spi$i.vcd
  python3 scripts/count_rx.py "build/spi$i.vcd" "build/logs/spi$i.log"
done
python3 scripts/fault_lab.py | tee build/logs/axi-faults.log
python3 scripts/fault_lab.py --spi | tee build/logs/spi-faults.log
