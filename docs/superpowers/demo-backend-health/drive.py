import json, os, subprocess, sys, time

binary, config, records = sys.argv[1], sys.argv[2], sys.argv[3]
env = dict(os.environ, COWORK_CONFIG=config, COWORK_RECORDS=records)
p = subprocess.Popen([binary], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                     stderr=subprocess.PIPE, env=env)

def send(obj):
    p.stdin.write((json.dumps(obj) + "\n").encode())
    p.stdin.flush()

send({"jsonrpc": "2.0", "id": 1, "method": "initialize",
      "params": {"protocolVersion": "2024-11-05", "capabilities": {},
                 "clientInfo": {"name": "demo", "version": "0"}}})
# read initialize reply
deadline = time.time() + 10
while time.time() < deadline:
    line = p.stdout.readline()
    if not line:
        break
    try:
        m = json.loads(line)
    except ValueError:
        continue
    if m.get("id") == 1:
        break
send({"jsonrpc": "2.0", "method": "notifications/initialized"})
start = time.time()
send({"jsonrpc": "2.0", "id": 2, "method": "tools/call",
      "params": {"name": "capabilities", "arguments": {}}})
deadline = time.time() + 20
answer = None
while time.time() < deadline:
    line = p.stdout.readline()
    if not line:
        break
    try:
        m = json.loads(line)
    except ValueError:
        continue
    if m.get("id") == 2:
        answer = m
        break
elapsed = time.time() - start
p.stdin.close()
p.terminate()
if answer is None:
    err = p.stderr.read().decode(errors="replace")
    print("NO REPLY to capabilities call; server stderr:")
    print(err[:2000])
    sys.exit(1)
result = answer.get("result", {})
for c in result.get("content", []):
    print(c.get("text", ""))
if result.get("isError"):
    print("(isError: true)")
print(f"== capabilities reply arrived in {elapsed:.2f}s ==")
