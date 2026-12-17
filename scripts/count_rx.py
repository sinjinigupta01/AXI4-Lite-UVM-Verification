"""Compare simulated and recorded transitions."""

import sys

active = False
last = count = 0
ids = {}
with open(sys.argv[1]) as stream:
    # Track only measured transitions.
    for raw in stream:
        line = raw.strip()
        if line.startswith("$var"):
            fields = line.split()
            ids[fields[4]] = fields[3]
        elif "measuring" in ids and line[1:] == ids["measuring"]:
            active = line[0] == "1"
        elif line.startswith("b") and line.split()[-1] == ids.get("rx_shift"):
            value = int(line.split()[0][1:], 2)
            if active:
                count += (last ^ value).bit_count()
            last = value
print("VCD transitions", count)
if count != int(sys.argv[2]) or not count:
    sys.exit("VCD mismatch")
