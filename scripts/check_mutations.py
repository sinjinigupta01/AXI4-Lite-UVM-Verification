"""Test register faults independently."""

from pathlib import Path
from subprocess import run, PIPE, STDOUT
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
RTL = ROOT / "rtl/axi_lite_regs.sv"
# Zero selects unmodified logic.
CASES = [
    ("W_FIRST", "if (have_address && have_data)", "if ((fault == 1 || have_address) && have_data)"),
    (
        "BUFFERED_DATA",
        "data_buffer[8*lane +: 8]",
        "((fault == 2) ? wdata[8*lane +: 8] : data_buffer[8*lane +: 8])",
    ),
    (
        "BYTE_MASK",
        "if (strobe_buffer[lane])",
        "if ((fault == 3) ? (|strobe_buffer) : strobe_buffer[lane])",
    ),
    (
        "ZERO_MASK",
        "strobe_buffer <= wstrb;",
        "strobe_buffer <= (fault == 4 && wstrb == 0) ? 4'hf : wstrb;",
    ),
    (
        "RANGE_SIDE_EFFECT",
        "if (mapped(address_buffer))",
        "if ((fault == 5) ? (address_buffer[1:0] == 0) : mapped(address_buffer))",
    ),
    ("B_STALL", "if (bvalid && bready)", "if (bvalid && (fault == 6 || bready))"),
    ("R_STALL", "if (rvalid && rready)", "if (rvalid && (fault == 7 || rready))"),
    (
        "OLD_DATA",
        "registers[araddr[3:2]]",
        "((fault == 8 && have_address && have_data && address_buffer == araddr)"
        " ? data_buffer : registers[araddr[3:2]])",
    ),
    (
        "FLUSH_AW",
        "have_address <= 0;\n      have_data",
        "have_address <= (fault == 9) && have_address;\n      have_data",
    ),
    ("ALIGN_ERROR", "addr[1:0] == 2'b00", "(fault == 10 || addr[1:0] == 2'b00)"),
]


def simulate(directory, source, cases):
    directory.mkdir()
    dut = directory / RTL.name
    dut.write_text(source)
    build = directory / "obj"
    result = run(
        [
            "verilator",
            "--binary",
            "--timing",
            "-j",
            "3",
            "--Mdir",
            str(build),
            "--top-module",
            "axi_corner_tb",
            str(dut),
            str(ROOT / "tb/axi_corner_tb.sv"),
        ],
        cwd=directory,
        stdout=PIPE,
        stderr=STDOUT,
        text=True,
        timeout=240,
    )
    if result.returncode:
        raise SystemExit(result.stdout)
    for num, tag in cases:
        test = run(
            [str(build / "Vaxi_corner_tb"), f"+fault={num}"],
            cwd=directory,
            stdout=PIPE,
            stderr=STDOUT,
            text=True,
            timeout=10,
        )
        if num == 0:
            ok = test.returncode == 0 and "CORNERS_PASS" in test.stdout
        else:
            ok = test.returncode != 0 and f"CHECK[{tag}]" in test.stdout
        if not ok:
            raise SystemExit(f"Unexpected result for {tag}:\n{test.stdout}")
        print("DETECTED" if num else "PASS", tag, flush=True)


def main():
    clean = RTL.read_text()
    modified = clean.replace(
        "  logic have_address",
        """  integer fault;
  initial if (!$value$plusargs("fault=%d", fault)) fault = 0;
  logic have_address""",
    )
    # Reuse one compiled model.
    for i, (tag, old, replacement) in enumerate(CASES, 1):
        if modified.count(old) != 1 or f"fault == {i} " not in replacement.replace(")", " "):
            raise SystemExit(f"Review mutation site for {tag}")
        modified = modified.replace(old, replacement)
    with TemporaryDirectory() as tmp:
        simulate(
            Path(tmp) / "injected",
            modified,
            [(0, "controls off")] + [(i, c[0]) for i, c in enumerate(CASES, 1)],
        )
        simulate(Path(tmp) / "original", clean, [(0, "original RTL")])
    if RTL.read_text() != clean:
        raise SystemExit("RTL changed during the run")


if __name__ == "__main__":
    main()
