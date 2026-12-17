import sys
from pathlib import Path


def read_flips(log_file):
    # Read testbench total
    for line in log_file.read_text().splitlines():
        if line.startswith("SPI_PASS "):
            return int(line.split("flips=")[1])
    sys.exit(f"Missing SPI_PASS in {log_file}")


def count_flips(vcd_file):
    # Match VCD signal names
    signals = {}
    active = False
    previous = 0
    count = 0

    with vcd_file.open() as trace:
        for line in trace:
            line = line.strip()
            if line.startswith("$var"):
                fields = line.split()
                signals[fields[4]] = fields[3]
            elif line[1:] == signals.get("measuring"):
                active = line[0] == "1"
            elif line.startswith("b"):
                bits, signal_id = line.split()
                if signal_id == signals.get("rx_shift"):
                    value = int(bits[1:], 2)
                    if active:
                        count += (previous ^ value).bit_count()
                    previous = value
    return count


if __name__ == "__main__":
    # Accept counts or logs
    source = sys.argv[2]
    expected = int(source) if source.isdigit() else read_flips(Path(source))
    measured = count_flips(Path(sys.argv[1]))
    print("VCD transitions", measured)
    if measured != expected or measured == 0:
        sys.exit(f"VCD mismatch: expected {expected}, got {measured}")
