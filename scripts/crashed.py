#!/usr/bin/env python3
# Says where the tests crashed: reads macOS's own crash reports of the last hour and names each step on the thread that fell over.
import glob, json, os, subprocess, time
for f in sorted(glob.glob(os.path.expanduser("~/Library/Logs/DiagnosticReports/*.ips")) + glob.glob("/Library/Logs/DiagnosticReports/*.ips")):
    if time.time() - os.path.getmtime(f) > 3600: continue
    try: r = json.loads(open(f, errors="replace").read().split("\n", 1)[1])
    except Exception as e: print(f, e); continue
    print("==", r.get("procName"), r.get("exception"), r.get("termination"), r.get("asi"), flush=True)
    images = r.get("usedImages", [])
    for t in r.get("threads", []):
        if not t.get("triggered"): continue
        print("thread", t.get("name"), t.get("queue"))
        for n, x in enumerate(t.get("frames", [])[:60]):
            i = images[x["imageIndex"]]; name = x.get("symbol", "?"); line = ""
            if os.path.exists(i.get("path", "")) and "BridgeTests" in i.get("name", "") + i.get("path", ""):
                line = subprocess.run(["atos", "-i", "-o", i["path"], "-l", hex(i["base"]), hex(i["base"] + x["imageOffset"] - (1 if n else 0))], capture_output=True, text=True).stdout.strip().replace("\n", " < ")
            print(f"{n:3} {i.get('name')}  {line or name}"[:700])
