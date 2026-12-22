#!/usr/bin/env python3
"""Talks to the running MacBridge the way an AI app does. Used by hand to check a build:
   python3 scripts/knock.py /Applications/MacBridge.app Tester            list the tools
   python3 scripts/knock.py /Applications/MacBridge.app Tester team '{}'  make one call
"""
import base64, json, os, subprocess, sys

app, name, *call = sys.argv[1:]
p = subprocess.Popen([f"{app}/Contents/MacOS/MacBridge", "connect", name], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
def ask(i, method, params):
    p.stdin.write(json.dumps({"jsonrpc": "2.0", "id": i, "method": method, "params": params}) + "\n"); p.stdin.flush()
    while True:
        line = p.stdout.readline()
        if not line: sys.exit("MacBridge closed the door.")
        m = json.loads(line)
        if m.get("id") == i: return m.get("result", m)
hello = ask(1, "initialize", {"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": "knock", "version": "1"}})
if not call:
    print(hello["serverInfo"], "\n" + hello["instructions"], "\n" + " ".join(t["name"] for t in ask(2, "tools/list", {})["tools"]))
else:
    r = ask(3, "tools/call", {"name": call[0], "arguments": json.loads(call[1] if len(call) > 1 else "{}")})
    out = os.environ.get("MACBRIDGE_BUILD")     # pictures land beside the build, to look at by hand
    for c in r.get("content", []):
        if c["type"] == "image" and out: open(f"{out}/pictures/knock.jpg", "wb").write(base64.b64decode(c["data"]))
    print("REFUSED" if r.get("isError") else "OK", *[c.get("text", f"<{c['type']}>") for c in r.get("content", [r])], sep="\n")
p.stdin.close()
