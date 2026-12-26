"""Compares examples/webAudioScenes.ms on Ion's graph with the same program in Chrome.

python3 examples/webAudioScenes.py        # CHROME=<path> names another browser of its kind
python3 examples/webAudioScenes.py emcc   # the wasm build against the js build, both in Chrome (needs emcc)
python3 examples/webAudioScenes.py live   # examples/webAudioLive.ms in Chrome instead; with emcc, its wasm build
Builds both, runs each, and prints every line that differs by more than TOLERANCE.
"""
import http.server, os, queue, shutil, subprocess, sys, tempfile, threading

TOLERANCE = 0.00002
MSC = os.environ.get("MSC", "msc")
CHROME = os.environ.get("CHROME") or shutil.which("google-chrome") or shutil.which("chromium") or "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
NO_WINDOWS_LOGON = '{"password_manager":{"os_password_blank":false,"os_password_last_changed":"99999999999999999"}}'
live, wasm = "live" in sys.argv[1:], "emcc" in sys.argv[1:]
SOURCE = "examples/webAudioLive.ms" if live else "examples/webAudioScenes.ms"
PAGE = b"""<!doctype html><meta charset=utf-8><script>
const lines = []; const log = console.log;
const done = () => fetch('/done', { method: 'POST', body: lines.join('\\n') });
console.log = (...a) => { const line = a.join(' '); lines.push(line); log(line); if (line === 'end') done(); };
addEventListener('error', (e) => { lines.push('error ' + e.message); done(); });
addEventListener('unhandledrejection', (e) => { lines.push('error ' + (e.reason?.stack ?? e.reason)); done(); });
</script><script src=/scenes.js KIND></script>"""


def inChrome(files):
	heard = queue.Queue()

	class Handler(http.server.BaseHTTPRequestHandler):
		def log_message(self, *a): pass
		def answer(self, kind, body):
			self.send_response(200)
			self.send_header("Content-Type", kind)
			self.end_headers()
			self.wfile.write(body)
		def do_GET(self):
			name = self.path.lstrip("/")
			if name == "scenes.js" and name not in files: name = "scenes"
			if name in files: self.answer("application/wasm" if name.endswith(".wasm") else "text/javascript", files[name])
			else: self.answer("text/html", PAGE.replace(b"KIND", b"" if any(f.endswith(".wasm") for f in files) else b"type=module"))
		def do_POST(self):
			body = self.rfile.read(int(self.headers["Content-Length"])).decode()
			self.answer("text/plain", b"")
			heard.put(body)

	server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
	threading.Thread(target=server.serve_forever, daemon=True).start()
	with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as profile:
		with open(os.path.join(profile, "Local State"), "w") as state: state.write(NO_WINDOWS_LOGON)
		page = subprocess.Popen([CHROME, "--headless=new", "--no-first-run", "--autoplay-policy=no-user-gesture-required", f"--user-data-dir={profile}", f"http://127.0.0.1:{server.server_port}/"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
		try:
			return heard.get(timeout=50).splitlines()
		finally:
			page.terminate()
			page.wait()


def built(*options):
	out = tempfile.mkdtemp(prefix="webAudioScenes")
	made = os.path.join(out, "scenes.js" if options else "scenes")
	return made, subprocess.Popen([MSC, "build", *options, SOURCE, f"--output={made}"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)


builds = [built("--os=emcc" if wasm else "--target=js")] if live else [built("--os=emcc") if wasm else built(), built("--target=js")]
for made, job in builds:
	said = job.communicate()[0].decode()
	if job.returncode: sys.exit(said)
first, page = builds[0], builds[-1]


def served(made):
	script = made if os.path.exists(made) else made + ".js"
	return inChrome({os.path.basename(f): open(os.path.join(os.path.dirname(script), f), "rb").read() for f in os.listdir(os.path.dirname(script)) if os.path.isfile(os.path.join(os.path.dirname(script), f))})


if live:
	lines = served(page[0])
	print("\n".join(lines))
	sys.exit(0 if "webAudioLive: all PASS" in lines else 1)

alone = None if wasm else subprocess.Popen([first[0]], stdout=subprocess.PIPE, text=True)
theirs = served(page[0])
ours = served(first[0]) if wasm else alone.communicate(timeout=50)[0].splitlines()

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
