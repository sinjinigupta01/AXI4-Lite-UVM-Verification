"""Run standalone stress, merge DUT-only Verilator counters and check bins."""
import sys
import subprocess
from pathlib import Path

out = Path("build/stress")
out.mkdir(parents=True, exist_ok=True)
seeds = list(map(int, sys.argv[1:])) or [*range(1,50),101]
bins = [0]*4
totals = [0]*3
points = {k:set() for k in ("line","branch","toggle")}
hits = {k:set() for k in points}
for seed in seeds:
    db = out / f"{seed}.dat"
    db.unlink(missing_ok=True)
    cmd = ["obj_dir/Vstress_top",f"+verilator+seed+{seed}",f"+CASE={seed}",
           f"+verilator+coverage+file+{db}"]
    result = subprocess.run(cmd,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,
                            timeout=45,text=True)
    (out/f"{seed}.log").write_text(result.stdout)
    rows = [l.split() for l in result.stdout.splitlines() if l.startswith("STRESS_PASS ")]
    if result.returncode or len(rows)!=1 or int(rows[0][1])!=seed:
        sys.exit(f"Replay python3 scripts/stress.py {seed}\n{result.stdout}")
    row=rows[0]
    print(*row)
    for i in range(3):
        totals[i]+=int(row[i+2])
    for i in range(4):
        bins[i]|=int(row[i+5],16)
    for line in db.read_text().splitlines():
        if not line.startswith("C '") or "rtl/axi_lite_peripheral.sv\x01" not in line:
            continue
        key,count=line.rsplit(" ",1)
        kind=key.split("\x01t\x02")[1].split("\x01")[0]
        if kind in points:
            points[kind].add(key)
            if int(count)>0:
                hits[kind].add(key)
print("seeds, reads, writes, collisions:",len(seeds),*totals)
for k,v in points.items():
    print(k,len(hits[k]),"/",len(v),f"{100*len(hits[k])/len(v):.2f}%")
    (out/f"{k}.miss").write_text("\n".join(sorted(v-hits[k])))
print("order/resp/stall, resp/stall, policy/mask, reset/delay:",*[x.bit_count() for x in bins])
if len(seeds)>=50 and bins!=[4095,15,2**48-1,65535]:
    sys.exit("functional coverage hole")
