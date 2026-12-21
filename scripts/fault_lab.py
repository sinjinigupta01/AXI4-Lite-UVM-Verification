"""Test isolated RTL mutations."""

from pathlib import Path
import subprocess
import tempfile
import sys

spi = "--spi" in sys.argv
cases = (
    [
        (
            "repeat_pop",
            "rx_request && !rx_empty",
            "(rx_request || (rvalid && araddr==36)) && !rx_empty",
        ),
        ("overwrite_full", "tx_request && !tx_full", "tx_request"),
        ("ignore_rx_full", " && (rx_count < 3'(DEPTH))", ""),
        ("bad_mode", ".cpol(config_bits[1])", ".cpol(~config_bits[1])"),
    ]
    if spi
    else [
        ("swap_bytes", "strobe_q <= wstrb;", "strobe_q <= {wstrb[3:2],wstrb[0],wstrb[1]};"),
        ("counter_stride", "performance_counter + 32'd1", "performance_counter + 32'd2"),
        ("lost_error", "(error_status & ~clear_err) | error_set_i",
         "(error_status | error_set_i) & ~clear_err"),
        ("duplicate_b", "if (bvalid && bready) bvalid <= 0;", "if (bvalid && bready) bvalid <= 1;"),
        (
            "live_status",
            "end else if (rvalid && rready) begin",
            "end else if (rvalid && !rready) rdata <= status_i; else if (rvalid && rready) begin",
        ),
        ("stale_aw", "have_aw <= 0;\n      have_w", "have_aw <= have_aw;\n      have_w"),
        (
            "lost_event",
            "(interrupt_status & ~clear_irq) | interrupt_set_i",
            "(interrupt_status | interrupt_set_i) & ~clear_irq",
        ),
    ]
)
source = Path("rtl/axi_spi.sv" if spi else "rtl/axi_lite_peripheral.sv")
top = "spi_loop" if spi else "stress_top"
extra = (
    [
        "-DAXI_SPI",
        "rtl/axi_lite_peripheral.sv",
        "build/spi/rtl/reset_sync.sv",
        "build/spi/rtl/spi_master.sv",
    ]
    if spi
    else []
)
baseline = source.read_text()
with tempfile.TemporaryDirectory() as tmp:
    rtl = Path(tmp) / source.name
    # Bracket faults with clean runs.
    for name, old, new in [("baseline", None, None), *cases, ("restored", None, None)]:
        if old and baseline.count(old) != 1:
            sys.exit(f"stale edit {name}")
        rtl.write_text(baseline.replace(old, new) if old else baseline)
        subprocess.run(
            [
                "verilator",
                "--binary",
                "--assert",
                "--timing",
                "--timescale",
                "1ns/1ps",
                "-j",
                "3",
                "--top",
                top,
                "--Mdir",
                tmp,
                *extra,
                str(rtl),
                f"tb/{top}.sv",
            ],
            stdout=subprocess.DEVNULL,
            check=True,
        )
        r = subprocess.run(
            [f"{tmp}/V{top}", "+verilator+seed+1", "+CASE=1"],
            cwd=tmp,
            timeout=30,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
        )
        if not old:
            if r.returncode or ("SPI_PASS" if spi else "STRESS_PASS") not in r.stdout:
                sys.exit(f"{name} failed {r.stdout}")
            print(name, "PASS", flush=True)
        else:
            if not r.returncode or "Assertion failed" not in r.stdout or "timeout" in r.stdout:
                sys.exit(f"survivor or unexpected exit: {name} {r.stdout}")
            failure = next(line for line in r.stdout.splitlines() if "Assertion failed" in line)
            if name == "ignore_rx_full" and "addr=00000004 expected=00000048" not in failure:
                sys.exit(f"Unexpected FIFO diagnostic: {failure}")
            print(name, "DETECTED", failure, flush=True)
if source.read_text() != baseline:
    sys.exit("source changed during run")
