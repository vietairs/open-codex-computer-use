import json, subprocess, sys, time, re
binpath, steps_file = sys.argv[1], sys.argv[2]
steps = json.load(open(steps_file))
p = subprocess.Popen([binpath, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)
mid = 0
def rpc(method, params, notify=False):
    global mid
    msg = {"jsonrpc": "2.0", "method": method, "params": params}
    if not notify:
        mid += 1; msg["id"] = mid
    p.stdin.write(json.dumps(msg) + "\n"); p.stdin.flush()
    if notify: return None
    while True:
        line = p.stdout.readline()
        if not line: return None
        try: r = json.loads(line)
        except Exception: continue
        if r.get("id") == mid: return r
rpc("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "smoke", "version": "1"}})
rpc("notifications/initialized", {}, notify=True)
out = []
ctx = {}
for s in steps:
    if "wait" in s: time.sleep(s["wait"]); continue
    args = json.loads(json.dumps(s["args"]))
    for k, v in list(args.items()):
        if isinstance(v, str) and v.startswith("@"):
            args[k] = ctx[v[1:]]
    r = rpc("tools/call", {"name": s["tool"], "arguments": args})
    res = r.get("result", {}) if r else {}
    text = "".join(c.get("text", "") for c in res.get("content", []) if c.get("type") == "text")
    if "capture" in s:
        name, pat = s["capture"]
        m = re.search(pat, text, re.M)
        ctx[name] = m.group(1) if m else None
    out.append({"tool": s["tool"], "args": args, "isError": res.get("isError"), "text": text})
p.stdin.close(); p.wait(timeout=10)
json.dump(out, open(steps_file + ".out", "w"), indent=1)
for o in out:
    print("---", o["tool"], o["args"].get("element_index", ""), o["args"].get("text", ""), "isError=", o["isError"])
    for l in o["text"].splitlines():
        if re.search(sys.argv[3] if len(sys.argv) > 3 else r"(HTML content|Hide sidebar|Show sidebar|AXHeading|AXLink|AXButton|focused|text entry area|may have run|is disabled|rror)", l, re.I):
            print("   ", l.strip()[:170])
