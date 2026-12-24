"""Compares examples/webAudioScenes.ms on Ion's graph with the same program in Chrome.

python3 examples/webAudioScenes.py        # CHROME=<path> names another browser of its kind
Builds both, runs the page headless, and prints each line that differs by more than TOLERANCE.
"""
import http.server, os, queue, shutil, subprocess, sys, tempfile, threading

TOLERANCE = 0.00002
MSC = os.environ.get("MSC", "msc")
CHROME = os.environ.get("CHROME") or shutil.which("google-chrome") or shutil.which("chromium") or "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
SOURCE = "examples/webAudioScenes.ms"
PAGE = b"""<!doctype html><meta charset=utf-8><script>
const lines = []; const log = console.log;
const done = () => fetch('/done', { method: 'POST', body: lines.join('\\n') });
console.log = (...a) => { const line = a.join(' '); lines.push(line); log(line); if (line === 'end') done(); };
addEventListener('error', (e) => { lines.push('error ' + e.message); done(); });
addEventListener('unhandledrejection', (e) => { lines.push('error ' + (e.reason?.stack ?? e.reason)); done(); });
</script><script type=module src=/scenes.js></script>"""


def inChrome(script):
	heard = queue.Queue()

	class Handler(http.server.BaseHTTPRequestHandler):
		def log_message(self, *a): pass
		def answer(self, kind, body):
			self.send_response(200)
			self.send_header("Content-Type", kind)
			self.end_headers()
			self.wfile.write(body)
		def do_GET(self): self.answer("text/javascript", script) if self.path == "/scenes.js" else self.answer("text/html", PAGE)
		def do_POST(self):
			body = self.rfile.read(int(self.headers["Content-Length"])).decode()
			self.answer("text/plain", b"")
			heard.put(body)

	server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
	threading.Thread(target=server.serve_forever, daemon=True).start()
	with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as profile:
		page = subprocess.Popen([CHROME, "--headless=new", "--no-first-run", f"--user-data-dir={profile}", f"http://127.0.0.1:{server.server_port}/"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
		try:
			return heard.get(timeout=50).splitlines()
		finally:
			page.terminate()
			page.wait()


def built(*options):
	out = tempfile.mkdtemp(prefix="webAudioScenes")
	made = os.path.join(out, "scenes")
	return made, subprocess.Popen([MSC, "build", *options, SOURCE, f"--output={made}"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)


native, page = built(), built("--target=js")
for made, job in (native, page):
	said = job.communicate()[0].decode()
	if job.returncode: sys.exit(said)
alone = subprocess.Popen([native[0]], stdout=subprocess.PIPE, text=True)
script = page[0] if os.path.exists(page[0]) else page[0] + ".js"
theirs = inChrome(open(script, "rb").read())
ours = alone.communicate(timeout=50)[0].splitlines()

red = 0
for a, b in zip(ours, theirs):
	left, right = a.split(" "), b.split(" ")
	same = len(left) == len(right)
	worst = 0.0
	if same:
		for x, y in zip(left, right):
			if x == y: continue
			try: worst = max(worst, abs(float(x) - float(y)))
			except ValueError: same = False
	if same and worst <= TOLERANCE: continue
	red += 1
	print(f"DIFFERS by {worst:.6f}\n  ion    {a[:230]}\n  chrome {b[:230]}")
if len(ours) != len(theirs):
	red += 1
	print(f"DIFFERS: {len(ours)} lines against {len(theirs)}; last {ours[-1:]} {theirs[-1:]}")
print(f"webAudioScenes: {len(ours)} lines, {red} differ")
sys.exit(1 if red else 0)
