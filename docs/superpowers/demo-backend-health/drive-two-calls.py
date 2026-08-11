import json, os, re, subprocess, sys, time

binary, config, records = sys.argv[1], sys.argv[2], sys.argv[3]
env = dict(os.environ, COWORK_CONFIG=config, COWORK_RECORDS=records)
p = subprocess.Popen([binary], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                     stderr=subprocess.PIPE, env=env)

def send(obj):
    p.stdin.write((json.dumps(obj) + "\n").encode())
    p.stdin.flush()

def read_reply(rid, timeout):
    deadline = time.time() + timeout
    while time.time() < deadline:
        line = p.stdout.readline()
        if not line:
            return None
        try:
            m = json.loads(line)
        except ValueError:
            continue
        if m.get("id") == rid:
            return m
    return None

send({"jsonrpc": "2.0", "id": 1, "method": "initialize",
      "params": {"protocolVersion": "2024-11-05", "capabilities": {},
                 "clientInfo": {"name": "demo", "version": "0"}}})
if read_reply(1, 10) is None:
    print("NO REPLY to initialize"); sys.exit(1)
send({"jsonrpc": "2.0", "method": "notifications/initialized"})

def capabilities(rid):
    start = time.time()
    send({"jsonrpc": "2.0", "id": rid, "method": "tools/call",
          "params": {"name": "capabilities", "arguments": {}}})
    m = read_reply(rid, 20)
    if m is None:
        print(f"NO REPLY to capabilities call id {rid}; server stderr:")
        print(p.stderr.read().decode(errors="replace")[:2000])
        sys.exit(1)
    text = "\n".join(c.get("text", "") for c in m.get("result", {}).get("content", []))
    return text, time.time() - start

first, t1 = capabilities(2)
print("== CALL 1 (stub alive) ==")
print(first)
print(f"== call 1 answered in {t1:.2f}s ==\n")
time.sleep(0.5)  # the one-shot stub has served its request and exited
second, t2 = capabilities(3)
print("== CALL 2 (same server process, stub gone) ==")
print(second)
print(f"== call 2 answered in {t2:.2f}s ==\n")

p.stdin.close()
p.terminate()

def field(text, name):
    m = re.search(rf"^{name}: (.+)$", text, re.M)
    return m.group(1) if m else None

rev1, rev2 = field(first, "configuration-snapshot-revision"), field(second, "configuration-snapshot-revision")
adm1, adm2 = field(first, "configuration-admission"), field(second, "configuration-admission")
print(f"call 1  reachability: {field(first, 'reachability')}   snapshot: {rev1}   admission: {adm1}")
print(f"call 2  reachability: {field(second, 'reachability')}   snapshot: {rev2}   admission: {adm2}")
if rev1 == rev2 and rev1 is not None and adm1 == adm2:
    print("== configuration facts byte-identical across both calls; only the observation moved ==")
else:
    print("== MISMATCH: configuration changed with probe results ==")
    sys.exit(1)
