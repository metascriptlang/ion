"""Compares examples/webAudioScenes.ms on Ion's graph with the same program in a browser.

python3 examples/webAudioScenes.py        # in a tab of Aside where it is installed; CHROME=<path> starts that browser
python3 examples/webAudioScenes.py emcc   # the wasm build against the js build, both in the browser (needs emcc)
python3 examples/webAudioScenes.py live   # examples/webAudioLive.ms in the browser instead; with emcc, its wasm build
Builds both, runs each, and prints every line that differs by more than TOLERANCE.
"""
import contextlib, http.server, json, os, queue, shutil, subprocess, sys, tempfile, threading

TOLERANCE = 0.00002
MSC = os.environ.get("MSC", "msc")
ASIDE = None if os.environ.get("CHROME") else shutil.which("aside")
CHROME = os.environ.get("CHROME") or shutil.which("google-chrome") or shutil.which("chromium") or "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
NO_WINDOWS_LOGON = '{"password_manager":{"os_password_blank":false,"os_password_last_changed":"99999999999999999"}}'
live, wasm = "live" in sys.argv[1:], "emcc" in sys.argv[1:]
SOURCE = "examples/webAudioLive.ms" if live else "examples/webAudioScenes.ms"
PAGE = b"""<!doctype html><meta charset=utf-8><script>
const lines = []; const log = console.log;
const done = () => fetch('/done', { method: 'POST', body: lines.join('\\n') }).then(() => { window.over = true; });
console.log = (...a) => { const line = a.join(' '); lines.push(line); log(line); if (line === 'end') done(); };
addEventListener('error', (e) => { lines.push('error ' + e.message); done(); });
addEventListener('unhandledrejection', (e) => { lines.push('error ' + (e.reason?.stack ?? e.reason)); done(); });
const loadScenes = () => { const s = document.createElement('script'); s.src = '/scenes.js'; KIND; document.head.append(s); };
location.search === '?tap' ? addEventListener('click', loadScenes, { once: true }) : loadScenes();
</script>"""
TAB = """const tab = await openTab(URL); await tab.mouse.click(50, 50);
for (let i = 0; i < 250 && !(await tab.evaluate(() => window.over)); i++) await sleep(200);
await closeTab(tab);"""


@contextlib.contextmanager
def opened(url):
	if ASIDE:
		tab = subprocess.Popen([ASIDE, "repl", TAB.replace("URL", json.dumps(url + "?tap"))], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
		yield
		said = tab.communicate(timeout=60)[0]
		if "[error" in said: print(said, file=sys.stderr)
		return
	with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as profile:
		with open(os.path.join(profile, "Local State"), "w") as state: state.write(NO_WINDOWS_LOGON)
		page = subprocess.Popen([CHROME, "--headless=new", "--no-first-run", "--autoplay-policy=no-user-gesture-required", f"--user-data-dir={profile}", url], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
		try: yield
		finally:
			page.terminate()
			page.wait()


def inBrowser(files):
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
			else: self.answer("text/html", PAGE.replace(b"KIND", b"" if any(f.endswith(".wasm") for f in files) else b"s.type = 'module'"))
		def do_POST(self):
			body = self.rfile.read(int(self.headers["Content-Length"])).decode()
			self.answer("text/plain", b"")
			heard.put(body)

	server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
	threading.Thread(target=server.serve_forever, daemon=True).start()
	with opened(f"http://127.0.0.1:{server.server_port}/"):
		return heard.get(timeout=50).splitlines()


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
	return inBrowser({os.path.basename(f): open(os.path.join(os.path.dirname(script), f), "rb").read() for f in os.listdir(os.path.dirname(script)) if os.path.isfile(os.path.join(os.path.dirname(script), f))})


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
	print(f"DIFFERS by {worst:.6f}\n  ion    {a[:230]}\n  browser {b[:230]}")
if len(ours) != len(theirs):
	red += 1
	print(f"DIFFERS: {len(ours)} lines against {len(theirs)}; last {ours[-1:]} {theirs[-1:]}")
print(f"webAudioScenes: {len(ours)} lines, {red} differ")
sys.exit(1 if red else 0)
