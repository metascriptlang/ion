import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from png import chunk, png

repo = Path(__file__).resolve().parents[3]
results = Path(sys.argv[1]).resolve()
results.mkdir(parents=True, exist_ok=True)
generator = [os.environ["ION"], "generate"]


def evaluators():
    roots = {tempfile.gettempdir(), *(os.environ.get(n, "") for n in ("TMPDIR", "TEMP", "TMP")), "/tmp"}
    return sorted(str(p) for r in roots if r and Path(r).is_dir() for p in Path(r).glob("ion-generator.*"))


def generate(name, manifest, output, expected, cwd=repo):
    arguments = [] if manifest is None else [str(manifest), str(output)]
    result = subprocess.run([*generator, *arguments], cwd=cwd,
                            text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    (results / (name + ".log")).write_text(result.stdout + result.stderr)
    if result.returncode != expected:
        raise RuntimeError(f"{name}: exit {result.returncode}, expected {expected}\n"
                           + result.stdout + result.stderr)


def tree(root):
    return {path.relative_to(root).as_posix(): path.read_bytes()
            for path in root.rglob("*") if path.is_file()}


leftover = evaluators()
first = results / "first"
second = results / "second"
generate("first", "examples/generator/project.ms", first.as_posix(), 0)
generate("second", "examples/generator/project.ms", os.path.relpath(second, repo), 0)
original = tree(first)
assert original == tree(second), "fresh processes produced different projects"
foreign = results / "foreign"
foreign.mkdir()
(foreign / "notes.txt").write_text("mine")
generate("overwrite", "examples/generator/project.ms", foreign, 1)
assert tree(foreign) == {"notes.txt": b"mine"}, "refusing a foreign directory changed it"
project_file = first / "IonGenerator.xcodeproj/project.pbxproj"
os.utime(project_file, (1, 1))
(first / "build").mkdir()
(first / "build/cache").write_text("kept")
(first / "dropped.txt").write_text("from an earlier manifest")
with (first / ".ionGenerated").open("a", newline="") as listing:
    listing.write("dropped.txt\n")
(first / "graph.json").write_text("stale")
generate("regenerate", "examples/generator/project.ms", first, 0)
assert (first / "build/cache").read_text() == "kept", "regeneration removed a build cache"
assert project_file.stat().st_mtime == 1, "regeneration rewrote an unchanged file"
shutil.rmtree(first / "build")
assert tree(first) == original, "regeneration left a dropped or stale file"
invalid = results / "invalid"
generate("invalid", "tooling/generator/tests/invalid.ms", invalid, 1)
assert not invalid.exists(), "invalid manifest created output"
missing_swift = results / "missing swift"
generate("missing-swift", "tooling/generator/tests/missingSwift.ms", missing_swift, 1)
assert "Swift source of MissingSwift does not exist: native/missing.swift" in (results / "missing-swift.log").read_text()
assert not missing_swift.exists(), "a missing Swift source created output"
icon_source = results / "icon source"
icon_source.mkdir()
(icon_source / "main.ms").write_text("export {};\n")
icon_images = {"app.png": png(1024, 1024), "small.png": png(512, 512), "alpha.png": png(1024, 1024, 6),
               "keyed.png": png(1024, 1024, extra=chunk(b"tRNS", b"\0" * 6)), "wide.png": png(432, 216), "text.png": b"not an image" * 9,
               "mono.png": png(108, 108, 6)}
for image, content in icon_images.items():
    (icon_source / image).write_bytes(content)


def icon_manifest(icon, foreground="", monochrome=""):
    path = icon_source / "project.ms"
    path.write_text(f"""import {{ Project, Target }} from "{(repo / 'tooling/generator/description').as_posix()}";
import {{ bundlePrefix }} from "{(repo / 'tooling/generator/plugins').as_posix()}";
const app = Target.mobileApp("Icon", "main.ms");
export const project: Project = {{ name: "Icon", plugins: [bundlePrefix("dev.ion")], targets: [{{
	...app, icon: "{icon}", android: {{ ...app.android, adaptiveIcon: {{ foreground: "{foreground}", background: "#0C0705", monochrome: "{monochrome}" }} }},
}}] }};
""")
    return path


for name, arguments, message in (
        ("icon-missing", ("gone.png",), "icon of 'Icon' does not exist: gone.png"),
        ("icon-small", ("small.png",), "icon of 'Icon' must be 1024x1024, got 512x512: small.png"),
        ("icon-alpha", ("alpha.png",), "icon of 'Icon' must have no alpha channel, which the App Store refuses: alpha.png"),
        ("icon-keyed", ("keyed.png",), "icon of 'Icon' must have no alpha channel, which the App Store refuses: keyed.png"),
        ("icon-text", ("text.png",), "icon of 'Icon' is not a PNG: text.png"),
        ("icon-wide-layer", ("app.png", "", "wide.png"), "android.adaptiveIcon.monochrome of 'Icon' must be square, got 432x216: wide.png")):
    refused_output = results / name
    generate(name, icon_manifest(*arguments), refused_output, 1)
    assert message in (results / (name + ".log")).read_text(), (results / (name + ".log")).read_text()
    assert not refused_output.exists(), "a refused icon created output"
with_icon = results / "with icon"
generate("icon", icon_manifest("app.png", "", "mono.png"), with_icon, 0)
ios_image = with_icon / "Icon-Assets.xcassets/AppIcon.appiconset/AppIcon.png"
android_images = with_icon / "app/src/main/res/mipmap-nodpi"
assert ios_image.read_bytes() == icon_images["app.png"] == (android_images / "app_icon.png").read_bytes()
assert (android_images / "ic_launcher_monochrome.png").read_bytes() == icon_images["mono.png"]
copied = ios_image.stat().st_mtime_ns
generate("icon-again", icon_manifest("app.png"), with_icon, 0)
assert ios_image.stat().st_mtime_ns == copied, "regeneration copied an unchanged icon"
assert not (android_images / "ic_launcher_monochrome.png").exists(), "a dropped layer stayed"
replaced = png(1024, 1024, extra=chunk(b"abCd", b""))
(icon_source / "app.png").write_bytes(replaced)
generate("icon-replaced", icon_manifest("app.png"), with_icon, 0)
assert ios_image.read_bytes() == replaced == (android_images / "app_icon.png").read_bytes(), "a replaced icon stayed old"



def splash_manifest(image, width, constructor="mobileApp"):
    path = icon_source / "project.ms"
    path.write_text(f"""import {{ Project, Target }} from "{(repo / 'tooling/generator/description').as_posix()}";
import {{ bundlePrefix }} from "{(repo / 'tooling/generator/plugins').as_posix()}";
export const project: Project = {{ name: "Splash", plugins: [bundlePrefix("dev.ion")], targets: [{{
	...Target.{constructor}("Splash", "main.ms"), splash: {{ backgroundColor: "#0C0705", image: "{image}", imageWidth: {width} }},
}}] }};
""")
    return path


for name, arguments, message in (
        ("splash-missing", ("gone.png", 100), "splash.image of 'Splash' does not exist: gone.png"),
        ("splash-text", ("text.png", 100), "splash.image of 'Splash' is not a PNG: text.png"),
        ("splash-cut", ("wide.png", 172), "splash.imageWidth of 'Splash' is 172, and Android 12 cuts a splash picture to a circle of "
                                          "192dp: the corners of wide.png fit up to 171")):
    refused_output = results / name
    generate(name, splash_manifest(*arguments), refused_output, 1)
    assert message in (results / (name + ".log")).read_text(), (results / (name + ".log")).read_text()
    assert not refused_output.exists(), "a refused splash created output"
generate("splash-ios-wide", splash_manifest("wide.png", 300, "iosApp"), results / "splash ios wide", 0)
with_splash = results / "with splash"
generate("splash", splash_manifest("wide.png", 171), with_splash, 0)
for copy in ("Splash-Assets.xcassets/Splash.imageset/Splash.png", "app/src/main/res/drawable-nodpi/splash_image.png"):
    assert (with_splash / copy).read_bytes() == icon_images["wide.png"]
assert 'android:height="85.500dp"' in (with_splash / "app/src/main/res/drawable/splash.xml").read_text()
assert 'constant="85.500"' in (with_splash / "Splash-Splash.storyboard").read_text()

android = results / "android nested" / "output with spaces"
generate("android", repo / "examples/generatorAndroid/project.ms", android, 0)
default = repo / "examples/generator/out/xcode"
shutil.rmtree(default, ignore_errors=True)
generate("default", None, None, 0, cwd=repo / "examples/generator")
assert tree(default) == original, "default manifest and output differ from the explicit run"
shutil.rmtree(default)
assert evaluators() == leftover, "an evaluator directory was left behind"
print("PASS: generator fresh-process determinism, relative and absolute native paths, "
      "foreign directory preserved, regeneration in place, invalid-manifest isolation, missing Swift source refused, nested Android output with spaces, default manifest and output, no evaluator left behind, app icon copied, kept, replaced, dropped and refused by name, splash copied and refused by name (22 invocations)")
print(f"generator logs={results}")
