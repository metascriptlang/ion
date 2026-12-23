import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import time

from png import png

repo = Path(__file__).resolve().parents[3]
results = Path(sys.argv[1]) / "ios with spaces"
results.mkdir()
source = results / "source with spaces"
shutil.copytree(repo / "examples/generatorIos", source)
manifest = source / "project.ms"
manifest.write_text(manifest.read_text().replace("../../tooling/generator/", str(repo / "tooling/generator") + "/")
                    .replace('"bundle"],', '"bundle"], icon: "app.png",'))
(source / "app.png").write_bytes(png(1024, 1024))
entry = source / "main.ms"
entry.write_text(entry.read_text().replace('"../../src/window"', '"' + str(repo / "src/window") + '"'))
sequence = 0


def run(name, args, *, env=None, success=True):
    global sequence
    sequence += 1
    result = subprocess.run([str(arg) for arg in args], cwd=repo, env=env,
                            text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    log = results / f"{sequence:02d}-{name}.log"
    log.write_text(result.stdout)
    if (result.returncode == 0) != success:
        raise RuntimeError(f"{name}: exit {result.returncode}; {log}\n" +
                           "\n".join(result.stdout.splitlines()[-15:]))
    return result.stdout


generator = [os.environ["ION"], "generate"]
for name in ("first", "second"):
    run("generate-" + name, [*generator, manifest, results / name])
project = results / "first/IonIos.xcodeproj"
pbx = project / "project.pbxproj"
for relative in ("graph.json", "IonIos.xcodeproj/project.pbxproj", "IonMain.m"):
    assert (results / "first" / relative).read_bytes() == (results / "second" / relative).read_bytes()
run("plutil", ["plutil", "-lint", pbx])
objects = json.loads(run("pbx-json", ["plutil", "-convert", "json", "-o", "-", pbx]))["objects"]
phases = [obj for obj in objects.values() if obj["isa"] == "PBXShellScriptBuildPhase"]
assert len(phases) == 1
assert not any(obj["isa"] == "PBXSourcesBuildPhase" for obj in objects.values())
resources = [obj for obj in objects.values() if obj["isa"] == "PBXCopyFilesBuildPhase"]
assert [(obj["dstSubfolderSpec"], obj["dstPath"]) for obj in resources] == [("7", "assets"), ("7", "")], resources
assert sorted(obj.get("lastKnownFileType") for obj in objects.values() if obj["isa"] == "PBXFileReference" and obj.get("lastKnownFileType") in ("file", "folder")) == ["file", "folder"]
for relative in ("IonIos-Info.plist",):
    assert (results / "first" / relative).read_bytes() == (results / "second" / relative).read_bytes()
script = results / "buildNative.sh"
script.write_text(phases[0]["shellScript"])
products = results / "products with spaces"
base = ["xcodebuild", "-project", project, "-target", "IonIos", "-jobs", "1",
        "ARCHS=arm64", "ONLY_ACTIVE_ARCH=YES", f"SYMROOT={products}",
        f"OBJROOT={results / 'objects with spaces'}"]


def build(name, configuration="Debug", sdk="iphonesimulator", *, success=True, settings=()):
    return run(name, base + ["-configuration", configuration, "-sdk", sdk, *settings, "build"],
               success=success)


def bundle(configuration="Debug", sdk="iphonesimulator"):
    return products / f"{configuration}-{sdk}/IonIos.app"


def metadata(configuration, sdk, platform):
    app = bundle(configuration, sdk)
    with (app / "Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    assert info["CFBundleIdentifier"] == "dev.ion.IonIos"
    assert info["UIFileSharingEnabled"] is True and info["LSSupportsOpeningDocumentsInPlace"] is True
    assert info["CFBundleDisplayName"] == "IonIos"
    assert (app / "bundle/nested/inner.txt").read_text() == "nested asset\n"
    assert info["MinimumOSVersion"] == "15.0"
    assert info["UIDeviceFamily"] == [1, 2]
    assert "UILaunchScreen" in info
    assert info["CFBundleIcons"]["CFBundlePrimaryIcon"]["CFBundleIconName"] == "AppIcon"
    assert info["CFBundleIcons~ipad"]["CFBundlePrimaryIcon"]["CFBundleIconName"] == "AppIcon"
    assert (app / "Assets.car").is_file() and (app / "AppIcon60x60@2x.png").is_file()
    orientations = [
        "UIInterfaceOrientationPortrait",
        "UIInterfaceOrientationPortraitUpsideDown",
        "UIInterfaceOrientationLandscapeLeft",
        "UIInterfaceOrientationLandscapeRight",
    ]
    assert info["UISupportedInterfaceOrientations~iphone"] == orientations
    assert info["UISupportedInterfaceOrientations~ipad"] == orientations
    output = run("macho-" + sdk + "-" + configuration,
                 ["xcrun", "vtool", "-show-build", app / "IonIos"])
    assert f"platform {platform}" in output
    assert "minos 15.0" in output


build("simulator-debug")
metadata("Debug", "iphonesimulator", "IOSSIMULATOR")
build("simulator-release", "Release")
metadata("Release", "iphonesimulator", "IOSSIMULATOR")
assert "All interface orientations must be supported" not in build("device-unsigned", sdk="iphoneos")
metadata("Debug", "iphoneos", "IOS")
build("simulator-signed", settings=("CODE_SIGNING_ALLOWED=YES", "CODE_SIGN_IDENTITY=-"))
run("verify-signature", ["codesign", "--verify", "--strict", "--verbose=2", bundle()])
signature = run("display-signature", ["codesign", "-dv", bundle()])
assert "Signature=adhoc" in signature

team_source = results / "team source"
shutil.copytree(source, team_source)
team_manifest = team_source / "project.ms"
team = os.environ.get("ION_IOS_TEAM", "TEAMID0000")
team_manifest.write_text(team_manifest.read_text().replace(
    '"bundle"],', f'"bundle"], developmentTeam: "{team}",'))
run("generate-team", [*generator, team_manifest, results / "team"])
team_pbx = (results / "team/IonIos.xcodeproj/project.pbxproj").read_text()
assert f'CODE_SIGN_STYLE = Automatic; DEVELOPMENT_TEAM = "{team}";' in team_pbx
assert "CODE_SIGNING_ALLOWED = NO" not in team_pbx and "CODE_SIGNING_ALLOWED = NO" in pbx.read_text()
if "ION_IOS_TEAM" in os.environ:
    team_products = results / "team products"
    run("device-team", ["xcodebuild", "-project", results / "team/IonIos.xcodeproj", "-target", "IonIos",
                        "-jobs", "1", "-configuration", "Debug", "-sdk", "iphoneos", "-allowProvisioningUpdates",
                        f"SYMROOT={team_products}", f"OBJROOT={results / 'team objects'}", "build"])
    device_app = team_products / "Debug-iphoneos/IonIos.app"
    assert f"TeamIdentifier={team}" in run("device-team-signature", ["codesign", "-dv", device_app])
    assert (device_app / "assets/marker.txt").read_text() == "ion asset\n"

available = json.loads(run("simulators", ["xcrun", "simctl", "list", "devices", "available", "--json"]))
candidates = [(runtime, device) for runtime, devices in available["devices"].items()
              if ".iOS-" in runtime for device in devices]
if not candidates:
    raise RuntimeError("iOS fixture requires an installed iOS simulator runtime and device type")
runtime, model = candidates[-1]
device = run("create-simulator", ["xcrun", "simctl", "create", "Ion generator fixture",
                                  model["deviceTypeIdentifier"], runtime]).strip()
try:
    run("boot", ["xcrun", "simctl", "boot", device])
    run("boot-ready", ["xcrun", "simctl", "bootstatus", device, "-b"])

    def launch(expected, configuration="Debug"):
        run("install", ["xcrun", "simctl", "install", device, bundle(configuration)])
        container = Path(run("container", ["xcrun", "simctl", "get_app_container", device,
                                            "dev.ion.IonIos", "data"]).strip())
        marker = container / "Documents/ion-generator.txt"
        marker.unlink(missing_ok=True)
        run("launch", ["xcrun", "simctl", "launch", "--terminate-running-process", device,
                       "dev.ion.IonIos"])
        deadline = time.monotonic() + 30
        while not marker.exists() and time.monotonic() < deadline:
            time.sleep(0.1)
        actual = marker.read_text()
        (results / f"{sequence:02d}-launched-value.txt").write_text(actual)
        assert actual == f"Ion iOS generator\nNative value: {expected}\nAsset: found", (
            f"expected native value {expected}, got {actual!r}; logs={results}")

    launch(17)
    run("screenshot", ["xcrun", "simctl", "io", device, "screenshot", results / "simulator.png"])
    launch(17, "Release")
    host = source / "host.m"
    header = source / "fixture.h"
    host.write_text(host.read_text().replace("ION_FIXTURE_VALUE + 0", "ION_FIXTURE_VALUE + 10"))
    build("native-source-edit")
    launch(27)
    header.write_text(header.read_text().replace("ION_FIXTURE_VALUE 17", "ION_FIXTURE_VALUE 23"))
    build("native-header-edit")
    launch(33)

    sdkroot = run("sdk-path", ["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"]).strip()
    archive = source / "libfixture.a"
    native = source / "archive.c"

    def replace_archive(value):
        native.write_text(f"int ionArchiveValue(void) {{ return {value}; }}\n")
        run("archive-compile", ["xcrun", "clang", "-target", "arm64-apple-ios15.0-simulator",
                                "-isysroot", sdkroot, "-c", native, "-o", source / "archive.o"])
        run("archive-replace", ["xcrun", "ar", "rcs", archive, source / "archive.o"])

    replace_archive(7)
    header.write_text(header.read_text() + "int32_t ionArchiveValue(void);\n")
    entry = source / "main.ms"
    entry.write_text(entry.read_text().replace("ionFixtureRun(0);", "ionFixtureRun(ionArchiveValue());") +
                     '\nextern function ionArchiveValue(): int32;\n' +
                     '@link("./libfixture.a");\n')
    build("archive-initial")
    launch(40)
    replace_archive(29)
    build("archive-replaced")
    launch(62)
    host.write_text(host.read_text() + "\n#error Ion fixture deliberate native failure\n")
    build("native-failure", success=False)
    assert not (bundle() / "IonIos").exists(), "failed compiler left a runnable stale executable"
    host.write_text(host.read_text().replace("\n#error Ion fixture deliberate native failure\n", ""))
    build("native-recovery")
    launch(62)

    # Target.swiftSources: Xcode builds the Swift files into libIonIosSwift.a, msc links it.
    native_dir = source / "native"
    native_dir.mkdir()
    swift_value = native_dir / "value.swift"
    swift_value.write_text('@_cdecl("ionSwiftValue")\npublic func ionSwiftValue() -> Int32 { 5 }\n')
    (native_dir / "speech.swift").write_text(
        "import AVFoundation\nimport Speech\n\n"
        '@_cdecl("ionSpeechAvailable")\npublic func ionSpeechAvailable() -> Int32 {\n'
        "    _ = AVAudioSession.sharedInstance()\n"
        "    if #available(iOS 26.0, *) { return SpeechTranscriber.isAvailable ? 1 : 0 }\n"
        "    return 0\n}\n")
    header.write_text(header.read_text() + "int32_t ionSwiftValue(void);\nint32_t ionSpeechAvailable(void);\n")
    entry.write_text(entry.read_text().replace("ionFixtureRun(ionArchiveValue());",
                                               "ionFixtureRun(ionArchiveValue() + ionSwiftValue() + ionSpeechAvailable() * 1000);") +
                     "extern function ionSwiftValue(): int32;\nextern function ionSpeechAvailable(): int32;\n")
    manifest.write_text(manifest.read_text().replace(
        'assets: ["assets/marker.txt", "bundle"],', 'assets: ["assets/marker.txt", "bundle"], swiftSources: ["native/value.swift", "native/speech.swift"],'))
    run("generate-swift", [*generator, manifest, results / "swift"])
    swift_pbx = (results / "swift/IonIos.xcodeproj/project.pbxproj").read_text()
    assert 'productType = "com.apple.product-type.library.static"' in swift_pbx
    swift_products = results / "swift products"
    swift_base = ["xcodebuild", "-project", results / "swift/IonIos.xcodeproj", "-target", "IonIos", "-jobs", "1",
                  "ARCHS=arm64", "ONLY_ACTIVE_ARCH=YES", f"SYMROOT={swift_products}",
                  f"OBJROOT={results / 'swift objects'}", "-configuration", "Debug", "-sdk", "iphonesimulator", "build"]
    swift_app = swift_products / "Debug-iphonesimulator/IonIos.app"

    def swift_launch(expected):
        run("swift-install", ["xcrun", "simctl", "install", device, swift_app])
        container = Path(run("swift-container", ["xcrun", "simctl", "get_app_container", device,
                                                  "dev.ion.IonIos", "data"]).strip())
        marker = container / "Documents/ion-generator.txt"
        marker.unlink(missing_ok=True)
        run("swift-launch", ["xcrun", "simctl", "launch", "--terminate-running-process", device, "dev.ion.IonIos"])
        deadline = time.monotonic() + 30
        while not marker.exists() and time.monotonic() < deadline:
            time.sleep(0.1)
        actual = marker.read_text()
        (results / f"{sequence:02d}-swift-launched-value.txt").write_text(actual)
        values = [f"Ion iOS generator\nNative value: {v}\nAsset: found" for v in expected]
        assert actual in values, f"expected native value in {expected}, got {actual!r}; logs={results}"

    # 62 from the archive step, plus the Swift export; +1000 where the simulator offers SpeechTranscriber.
    run("swift-build", swift_base)
    links = run("swift-links", ["otool", "-L", swift_app / "IonIos"])
    assert "Speech.framework" in links and "libswiftAVFoundation" in links, links
    swift_launch([67, 1067])
    swift_value.write_text(swift_value.read_text().replace("{ 5 }", "{ 8 }"))
    run("swift-edit", swift_base)
    swift_launch([70, 1070])
    swift_value.write_text(swift_value.read_text() + '\nlet ionFixtureBroken: Int = "deliberate"\n')
    run("swift-failure", swift_base, success=False)
    assert not (swift_app / "IonIos").exists(), "failed Swift build left a runnable stale executable"
    swift_value.write_text(swift_value.read_text().replace('\nlet ionFixtureBroken: Int = "deliberate"\n', ""))
    run("swift-recovery", swift_base)
    swift_launch([70, 1070])

    script_env = dict(os.environ, PLATFORM_NAME="iphonesimulator", ARCHS="arm64",
                      CONFIGURATION="Debug", SDKROOT=sdkroot, IPHONEOS_DEPLOYMENT_TARGET="15.0",
                      TARGET_TEMP_DIR=str(results / "invalid temp"),
                      TARGET_BUILD_DIR=str(results / "invalid products"), EXECUTABLE_PATH="IonIos.app/IonIos")
    for key, value, diagnostic in (("PLATFORM_NAME", "watchos", "unsupported SDK platform"),
                                   ("CONFIGURATION", "Profile", "unsupported configuration"),
                                   ("ARCHS", "arm64 x86_64", "unsupported architecture set")):
        output = run("reject-" + key, ["/bin/sh", script], env=dict(script_env, **{key: value}), success=False)
        assert diagnostic in output
    assert pbx.read_bytes() == (results / "second/IonIos.xcodeproj/project.pbxproj").read_bytes()
    assert not (source / "out").exists(), "Xcode build polluted the shared source tree"
finally:
    run("shutdown", ["xcrun", "simctl", "shutdown", device])
    run("delete-simulator", ["xcrun", "simctl", "delete", device])

print("PASS: iOS deterministic generation, simulator Debug/Release launch, ad-hoc signing, unsigned device, metadata, spaced paths, source/header/archive/Swift rebuilds, Swift Speech linking, failure propagation and environment rejection")
print(f"ios logs={results}")
