#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Yasuo Hojo
# Integration test (source buffers): with the real HyperBuf.app (debug build, WKWebView),
#   checks that a link in a document to a text file that is not Markdown opens it as highlighted text with line numbers
#   (docs/dev/buffer-model.md §2.3): line anchors, the reference history, reload on change, the refusals
#   (binary, too large, C-x C-f) and the time a file at the size limit takes to show.
# Key input fires KeyboardEvent inside the page. Needs a GUI session.
# Does not use the user's real socket, config or trusted roots.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(pwd)"

app/macos/scripts/make-app.sh debug >/dev/null
app="$root/app/macos/.build/HyperBuf.app"

tmp="$(cd "$(mktemp -d)" && pwd -P)"
cleanup() {
  pkill -f "$app/Contents/MacOS/HyperBuf" 2>/dev/null || true
  rm -rf "$tmp"
}
trap cleanup EXIT
mkdir -p "$tmp/cmd" "$tmp/sock"

w="$tmp/work"
mkdir -p "$w/src" "$w/secret"
cat > "$w/doc.md" <<'MD'
# Doc

- [code](src/a.ts)
- [line](src/long.js#L200)
- [range](src/long.js#L120-L130)
- [make](Makefile)
- [html](page.html)
- [binary](bin.dat)
- [big](big.log)
- [limit](limit.log)
- [minified](min.json)
- [warned](secret/key.txt)
- [missing](none.txt)
MD
printf 'const a: number = 1;\n/* multi\n   line */\nexport { a };\n' > "$w/src/a.ts"
python3 - "$w" <<'PY'
import sys
w = sys.argv[1]
open(w + "/src/long.js", "w").write("".join(f"const v{i} = {i}; // needle{i}\n" for i in range(1, 301)))
open(w + "/Makefile", "w").write("all:\n\techo hi\n")
open(w + "/page.html", "w").write('<script>window.pwned = 1</script><img src=x onerror="window.pwned = 1">\n')
open(w + "/bin.dat", "wb").write(b"\x89PNG\x00\x01\x02")
line = "2026-12-02 12:00:00 INFO request handled in 12ms path=/api/items\n"
open(w + "/big.log", "w").write(line * (1024 * 1024 // len(line) + 1))
open(w + "/limit.log", "w").write(line * (1024 * 1024 // len(line)))
open(w + "/min.json", "w").write("[" + ",".join('{"id":%d,"name":"item"}' % i for i in range(20000)) + "]\n")
open(w + "/secret/key.txt", "w").write("TOP SECRET\n")
PY
cat > "$tmp/config.json" <<JSON
{ "allowPaths": ["$tmp"], "warnPaths": ["$w/secret"] }
JSON

export TMP_DIR="$tmp" WORK_DIR="$w"
open -a "$app" \
  --env "HYPERBUF_SOCKET_PATH=$tmp/sock/hb.sock" \
  --env "HYPERBUF_TRUSTED_ROOTS=$tmp/trusted.json" \
  --env "HYPERBUF_SESSION_DIR=$tmp/sessions" \
  --env "HYPERBUF_TEST_OPEN_LOG=$tmp/open.log" \
  --env "HYPERBUF_TRUSTED_SITES=$tmp/sites.json" \
  --env "HYPERBUF_CONFIG=$tmp/config.json" \
  --env "HYPERBUF_TEST_COMMANDS=$tmp/cmd" \
  --args "$w/doc.md"

python3 - <<'PY'
import json, os, sys, time

tmp = os.environ["TMP_DIR"]
w = os.environ["WORK_DIR"]
cmd_dir = os.path.join(tmp, "cmd")
failures = []
seq = [0]

def check(name, condition, detail=""):
    print(("  ✔ " if condition else "  ✘ ") + name + ("" if condition else f"  {detail}"))
    if not condition:
        failures.append(name)

def page(js, timeout=60):
    seq[0] += 1
    name = f"{seq[0]:03d}"
    open(f"{cmd_dir}/{name}.js.tmp", "w", encoding="utf-8").write(js)
    os.rename(f"{cmd_dir}/{name}.js.tmp", f"{cmd_dir}/{name}.js")
    deadline = time.time() + timeout
    while not os.path.exists(f"{cmd_dir}/{name}.result"):
        if time.time() > deadline:
            raise RuntimeError("No response from the page: " + js[:80])
        time.sleep(0.05)
    text = open(f"{cmd_dir}/{name}.result", encoding="utf-8").read()
    if text.startswith("ERROR"):
        raise RuntimeError(text)
    return text.removeprefix("RESULT: ")

HELPERS = """
const W = %s;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const hb = window.__hyperbuf;
const fire = async (k, code, mods = {}) => { window.dispatchEvent(new KeyboardEvent('keydown', { key: k, code, bubbles: true, cancelable: true, ...mods })); await sleep(80); };
const input = () => document.getElementById('prompt-input');
const typeIn = (t) => { input().value = t; input().dispatchEvent(new Event('input')); };
const pressIn = (k, code, mods = {}) => input().dispatchEvent(new KeyboardEvent('keydown', { key: k, code, bubbles: true, cancelable: true, ...mods }));
const label = () => document.getElementById('prompt-label').textContent;
const sel = () => document.querySelector('.win.selected');
const body = () => sel().querySelector('.content');
const echo = () => document.getElementById('echo').textContent;
const ml = (part) => sel().querySelector('.ml-' + part).textContent;
const lines = () => body().querySelectorAll('.source-view .line');
const click = async (text, wait = 500) => { [...body().querySelectorAll('a')].find((a) => a.textContent === text).click(); await sleep(wait); };
const back = async () => { await hb.commands['back'](); hb.ctx.views.refresh(); await sleep(200); };
const state = () => ({ name: ml('name'), pos: ml('pos'), hist: ml('hist'), lines: lines().length, echo: echo(), colored: body().querySelectorAll('.source-view [class^="pl-"]').length });
"""
def run(body, timeout=60):
    return json.loads(page(HELPERS % json.dumps(w) + body, timeout))

t0 = time.time()
while time.time() - t0 < 60:
    try:
        if page("return String(!!window.__hyperbuf)", timeout=5) == "true":
            break
    except RuntimeError:
        pass
    time.sleep(0.3)
else:
    sys.exit("The app did not start")
time.sleep(0.5)

print("Following a link to a source file")
r = run("""
await click('code');
const first = lines()[0];
const numbered = getComputedStyle(first, '::before').content;
const a = { ...state(), text: body().querySelector('.source-view').textContent, numbered, comment: lines()[2].querySelector('.pl-c') !== null };
await back();
const b = state();
await hb.commands['forward'](); hb.ctx.views.refresh(); await sleep(200);
const c = state();
await back();
return JSON.stringify({ a, b, c });
""")
check("the file is shown one element per line, with its text unchanged", r["a"]["lines"] == 4 and r["a"]["text"] == open(w + "/src/a.ts").read(), r["a"])
check("it is highlighted, and a multi-line comment is colored on each line", r["a"]["colored"] > 0 and r["a"]["comment"], r["a"])
check("line numbers are generated content (not part of the text)", r["a"]["numbered"] in ('"1"', "attr(data-source-line)"), r["a"]["numbered"])
check("the mode line shows the file name and the line", r["a"]["name"].startswith("a.ts") and "L1" in r["a"]["pos"], r["a"])
check("the visit is pushed onto the reference history; Back returns to the document and Forward to the file",
      "2/2" in r["a"]["hist"] and r["b"]["name"].startswith("doc.md") and "1/2" in r["b"]["hist"] and r["c"]["name"].startswith("a.ts"), r)

print("Line anchors")
r = run("""
await click('line');
const a = state();
await back();
await click('range');
const b = state();
const going = hb.commands['goto-line'](); await sleep(150); typeIn('250'); pressIn('Enter', 'Enter'); await going; hb.ctx.views.refresh(); await sleep(200);
const c = state();
await back(); await back();
return JSON.stringify({ a, b, c });
""")
check("#L200 opens the file at line 200", r["a"]["pos"].endswith("L200"), r["a"])
check("#L120-L130 opens at the start of the range", r["b"]["pos"].endswith("L120"), r["b"])
check("goto-line works in a source buffer", r["c"]["pos"].endswith("L250"), r["c"])

print("Content is not interpreted")
r = run("""
await click('make');
const make = state();
await back();
await click('html');
const html = { ...state(), pwned: window.pwned === 1, tags: body().querySelectorAll('script, img').length };
await back();
return JSON.stringify({ make, html });
""")
check("a file without an extension is highlighted by its name (Makefile)", r["make"]["lines"] == 2 and r["make"]["colored"] > 0, r["make"])
check("HTML is shown as text: no element is created and no script runs", r["html"]["lines"] == 1 and not r["html"]["pwned"] and r["html"]["tags"] == 0, r["html"])

print("Refusals")
r = run("""
await click('binary'); const binary = state();
await click('big'); const big = state();
await click('missing'); const missing = state();
await fire('x','KeyX',{ctrlKey:true}); await fire('f','KeyF',{ctrlKey:true}); await sleep(200);
typeIn(W + '/src/a.ts'); pressIn('Enter', 'Enter'); await sleep(300);
const typed = { ...state(), prompt: label() };
pressIn('g','KeyG',{ctrlKey:true}); await sleep(100);
await hb.open(W + '/doc.md'); await sleep(200);
return JSON.stringify({ binary, big, missing, typed });
""")
check("a binary file is not opened", r["binary"]["name"].startswith("doc.md") and "not a UTF-8 text file" in r["binary"]["echo"], r["binary"])
check("a file over 1 MB is not opened", r["big"]["name"].startswith("doc.md") and "too large" in r["big"]["echo"], r["big"])
check("a missing file is not opened", r["missing"]["name"].startswith("doc.md") and "not found" in r["missing"]["echo"], r["missing"])
check("C-x C-f does not open a source file (links only): the input stays", r["typed"]["name"].startswith("doc.md") and r["typed"]["prompt"] == "Find file: ", r["typed"])

print("Warn path")
r = run("""
await click('warned', 300);
const asked = label();
typeIn('no'); pressIn('Enter', 'Enter'); await sleep(300);
return JSON.stringify({ asked, after: state() });
""")
check("a link to a text file under a warn path is confirmed, and 'no' does not open it",
      "warn path" in r["asked"] and r["after"]["name"].startswith("doc.md"), r)

print("Size limits")
r = run("""
const t0 = performance.now();
await click('limit', 0);
while (!ml('name').startsWith('limit.log')) await sleep(20);
await new Promise((res) => requestAnimationFrame(() => setTimeout(res, 0)));
const ms = Math.round(performance.now() - t0);
const limit = { ...state(), ms, render: Math.round(hb.ctx.views.stats.ms) };
const s0 = performance.now();
body().scrollTop = body().scrollHeight; await sleep(100);
const bottom = { pos: ml('pos'), ms: Math.round(performance.now() - s0) };
await back();
const t1 = performance.now();
await click('minified', 0);
while (!ml('name').startsWith('min.json')) await sleep(20);
const min = { ...state(), ms: Math.round(performance.now() - t1) };
await back();
return JSON.stringify({ limit, bottom, min });
""", timeout=120)
n = len(open(w + "/limit.log").read().splitlines())
print(f"    (a 1 MB log of {n} lines: {r['limit']['ms']} ms to show, render {r['limit']['render']} ms; minified 1-line JSON: {r['min']['ms']} ms)")
check("a file at the size limit opens, as plain text (too large to highlight)", r["limit"]["lines"] == n and r["limit"]["colored"] == 0, r["limit"])
check("it shows within 3 seconds", r["limit"]["ms"] < 3000, r["limit"])
check("the mode line follows to the last lines", "Bot" in r["bottom"]["pos"] and int(r["bottom"]["pos"].split("L")[-1]) > n - 200, r["bottom"])
check("a minified one-line file opens without highlighting, within 3 seconds", r["min"]["lines"] == 1 and r["min"]["colored"] == 0 and r["min"]["ms"] < 3000, r["min"])

print("Reload on change")
run("await click('line'); return '1';")
open(w + "/src/long.js", "a").write("const added = 1;\n")
time.sleep(1.5)
r = run("const s = state(); await back(); return JSON.stringify(s);")
check("an external change is reloaded, keeping the position", r["lines"] == 301 and r["pos"].endswith("L200"), r)

if failures:
    print(f"\nNG: {len(failures)} failure(s)")
    sys.exit(1)
print("\nOK")
PY
