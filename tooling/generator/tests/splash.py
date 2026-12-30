"""Opens a generated app that draws nothing for a while and measures the system's splash on the screen: a picture in the
middle of a colour, then the colour alone.
splash.py ios|android <new results directory>, with ION naming a built `ion`. On Android it starts the AVD named by
ION_ANDROID_AVD, or a new one on the unpacked system image in ION_ANDROID_SYSTEM."""
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import time

from png import png

platform, results = sys.argv[1], Path(sys.argv[2]).resolve()
repo = Path(__file__).resolve().parents[3]
results.mkdir(parents=True)
source = results / "source"
picture = (0x20, 0x20, 0x20)
# The iOS 26.5 simulator takes a splash's sRGB numbers for Display P3, a picture's too; the same storyboard
# opened by the app has the declared colour.
background = {"ios": (27, 103, 211), "android": (0x33, 0x66, 0xCC)}[platform]
width, height = 171, 85.5
hold = 60


def run(name, *args, cwd=repo):
    done = subprocess.run([str(arg) for arg in args], cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    (results / f"{name}.log").write_bytes(done.stdout)
    if done.returncode:
        raise RuntimeError(f"{name}: exit {done.returncode}\n" + "\n".join(done.stdout.decode(errors="replace").splitlines()[-15:]))
    return done.stdout


def edit(path, old, new):
    text = path.read_text()
    assert text.count(old) == 1, f"{path} no longer has {old!r} once"
    path.write_text(text.replace(old, new))


def declare(splash):
    manifest = source / "project.ms"
    manifest.write_text(re.sub("splash: .*? },", f"splash: {splash},", manifest.read_text()))
    run("generate", os.environ["ION"], "generate", manifest, results / "project")


def copy_fixture(fixture, native, entry):
    shutil.copytree(repo / "examples" / fixture, source)
    for path, prefix in ((source / "project.ms", "tooling/"), (source / "main.ms", "src/")):
        path.write_text(path.read_text().replace(f'"../../{prefix}', f'"{repo}/{prefix}'))
    edit(source / "project.ms", '"bundle"],', '"bundle"], splash: { },')
    (source / "logo.png").write_bytes(png(684, 342))
    edit(source / native, entry, f"{entry}\n\tsleep({hold});")
    edit(source / native, '#include "fixture.h"', '#include "fixture.h"\n#include <unistd.h>')


splashes = {
    "picture": '{ backgroundColor: "#36C", image: "logo.png", imageWidth: 171 }',
    "colour": '{ backgroundColor: "#36C" }',
}


def picture_fault(size, near, scale):
    middle_x, middle_y = size[0] / 2, size[1] / 2
    columns = [x for x in range(size[0]) if near(x, middle_y, picture)]
    rows = [y for y in range(size[1]) if near(middle_x, y, picture)]
    if not columns or not rows:
        return "no picture in the middle"
    seen = (len(columns) / scale, len(rows) / scale, (columns[0] + columns[-1] + 1) / 2 - middle_x, (rows[0] + rows[-1] + 1) / 2 - middle_y)
    if abs(seen[0] - width) > 1 or abs(seen[1] - height) > 1 or abs(seen[2]) > 2 or abs(seen[3]) > 2:
        return "the picture is %.1f x %.1f, off the middle by %.1f, %.1f pixels" % seen
    for left in (-1, 1):
        for top in (-1, 1):
            corner = [middle_x + left * width * scale / 2, middle_y + top * height * scale / 2]
            if not near(corner[0] - left * 3, corner[1] - top * 3, picture):
                return "a corner of the picture is cut"
            if not near(corner[0] + left * 3, corner[1] + top * 3, background):
                return "the colour does not surround the picture"
    return None


def fault(name, size, pixel, scale):
    """What differs from the splash of that name, or None."""
    def near(x, y, color):
        return all(abs(a - b) <= 12 for a, b in zip(pixel(round(x), round(y)), color))

    if name == "picture":
        wrong = picture_fault(size, near, scale)
        if wrong:
            return wrong
    elif not near(size[0] / 2, size[1] / 2, background):
        return f"{pixel(size[0] // 2, size[1] // 2)} in the middle is not the colour"
    for x in (0.05, 0.5, 0.95):
        for y in (0.15, 0.3, 0.7, 0.9):
            if not near(size[0] * x, size[1] * y, background):
                return f"{pixel(round(size[0] * x), round(size[1] * y))} at {x}, {y} of the screen is not the colour"
    return None


def watch(device, name, shoot, scale):
    began = time.monotonic()
    while True:
        wrong = fault(name, *shoot(), scale)
        seconds = time.monotonic() - began
        if wrong is None:
            time.sleep(1)
            wrong = fault(name, *shoot(), scale)
        if wrong is None:
            print(f"PASS {device}, {name}: seen {seconds:.1f} s after the launch", flush=True)
            return
        if seconds > hold - 10:
            raise SystemExit(f"FAIL {device}, {name}: {wrong}; screenshots in {results}")
        time.sleep(0.3)


def bitmap(path):
    data = path.read_bytes()
    start, = struct.unpack_from("<I", data, 10)
    columns, rows, _, bits = struct.unpack_from("<iiHH", data, 18)
    stride = (columns * bits // 8 + 3) // 4 * 4

    def pixel(x, y):
        at = start + (y if rows < 0 else rows - 1 - y) * stride + x * bits // 8
        return data[at + 2], data[at + 1], data[at]
    return (columns, abs(rows)), pixel


def ios():
    runtimes = json.loads(run("runtimes", "xcrun", "simctl", "list", "runtimes", "--json"))["runtimes"]
    runtime = [r for r in runtimes if r["isAvailable"] and "iOS" in r["name"]][-1]
    model = [d for d in runtime["supportedDeviceTypes"] if d["name"].startswith("iPhone")][-1]
    device = run("create", "xcrun", "simctl", "create", "Ion splash probe", model["identifier"], runtime["identifier"]).decode().strip()
    try:
        booting = subprocess.Popen(["xcrun", "simctl", "bootstatus", device, "-b"], stdout=subprocess.DEVNULL)
        copy_fixture("generatorIos", "host.m", "void ionFixtureRun(int32_t value) {")
        build = ("xcodebuild", "-project", results / "project/IonIos.xcodeproj", "-target", "IonIos", "-configuration", "Debug",
            "-sdk", "iphonesimulator", "ARCHS=arm64", f"SYMROOT={results / 'products'}", f"OBJROOT={results / 'objects'}", "build")

        def shoot():
            run("screenshot", "xcrun", "simctl", "io", device, "screenshot", results / "screen.png")
            run("sips", "sips", "-s", "format", "bmp", results / "screen.png", "--out", results / "screen.bmp")
            return bitmap(results / "screen.bmp")
        for name, splash in splashes.items():
            declare(splash)
            run("xcodebuild", *build)
            assert booting.wait() == 0
            scale = float(run("scale", "xcrun", "simctl", "getenv", device, "SIMULATOR_MAINSCREEN_SCALE"))
            subprocess.run(["xcrun", "simctl", "uninstall", device, "dev.ion.IonIos"])
            run("install", "xcrun", "simctl", "install", device, results / "products/Debug-iphonesimulator/IonIos.app")
            run("launch", "xcrun", "simctl", "launch", device, "dev.ion.IonIos")
            watch(f"{runtime['name']}, {model['name']}", name, shoot, scale)
    finally:
        subprocess.run(["xcrun", "simctl", "shutdown", device], capture_output=True)
        subprocess.run(["xcrun", "simctl", "delete", device])


def new_avd(system):
    home = results / "avd"
    (home / "splash.avd").mkdir(parents=True)
    (home / "splash.ini").write_text(f"path={home}/splash.avd\ntarget=android-30\n")
    (home / "splash.avd/config.ini").write_text(
        "abi.type=arm64-v8a\nhw.cpu.arch=arm64\nhw.cpu.ncore=4\nhw.ramSize=2048\nhw.lcd.width=1080\nhw.lcd.height=2280\n"
        f"hw.lcd.density=440\nhw.keyboard=yes\ndisk.dataPartition.size=2G\nimage.sysdir.1={system}/\n")
    os.environ["ANDROID_AVD_HOME"] = str(home)
    return ["-avd", "splash", "-sysdir", system]


def android():
    sdk = Path(os.environ.get("ANDROID_HOME") or Path.home() / "Library/Android/sdk")
    os.environ["ANDROID_HOME"] = str(sdk)
    port = os.environ.get("ION_ANDROID_PORT", "5588")
    adb = [sdk / "platform-tools/adb", "-s", "emulator-" + port]
    assert "emulator-" + port not in run("devices", adb[0], "devices").decode(), f"emulator-{port} is in use"
    system = os.environ.get("ION_ANDROID_SYSTEM")
    avd = new_avd(system) if system else ["-avd", os.environ.get("ION_ANDROID_AVD", "Pixel_9_Pro"), "-read-only"]
    emulator = subprocess.Popen([sdk / "emulator/emulator", *avd, "-port", port, "-no-window", "-no-audio", "-no-snapshot-save", "-no-boot-anim"],
                                stdout=(results / "emulator.log").open("w"), stderr=subprocess.STDOUT)
    try:
        copy_fixture("generatorAndroid", "fixture.c", "Java_dev_metascript_app_NativeApp_start(JNIEnv *env, jclass cls, jobject root) {")
        deadline = time.monotonic() + 300
        while subprocess.run([*map(str, adb), "shell", "getprop", "sys.boot_completed"], capture_output=True).stdout.strip() != b"1":
            assert emulator.poll() is None and time.monotonic() < deadline, f"the emulator did not boot, {results}/emulator.log"
            time.sleep(1)
        scale = int(run("density", *adb, "shell", "wm", "density").split()[-1]) / 160
        version = run("version", *adb, "shell", "getprop", "ro.build.version.release").decode().strip()

        def shoot():
            raw = run("screen", *adb, "exec-out", "screencap")
            columns, rows = struct.unpack_from("<II", raw)
            start = len(raw) - columns * rows * 4
            return (columns, rows), lambda x, y: tuple(raw[start + (y * columns + x) * 4 + c] for c in range(3))
        for name, splash in splashes.items():
            declare(splash)
            run("gradle", results / "project/gradlew", "--no-daemon", "--console=plain", "assembleDebug", cwd=results / "project")
            subprocess.run([*map(str, adb), "uninstall", "dev.ion.IonAndroid"], capture_output=True)
            run("install", *adb, "install", results / "project/app/build/outputs/apk/debug/app-debug.apk")
            run("launch", *adb, "shell", "am", "start", "-n", "dev.ion.IonAndroid/dev.metascript.app.MainActivity")
            try:
                watch("Android " + version, name, shoot, scale)
            finally:
                (results / f"{name}.png").write_bytes(run("screenshot", *adb, "exec-out", "screencap", "-p"))
    finally:
        emulator.terminate()
        emulator.wait(timeout=60)


{"ios": ios, "android": android}[platform]()
