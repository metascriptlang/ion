import { Project, Target, Platform, StatusBarStyle, Orientation, ScreenEdge, SystemGestures, plistBoolean, plistString } from "../description";
import { bundlePrefix } from "../plugins";
import { resolve } from "../resolve";
import { gradleProject, GeneratedFile, nativeLibrary } from "../gradle";
import { xcodeProject } from "../xcode";
import { render as renderProjects } from "../generate";
import { androidSplash, iosSplash } from "../splash";
import { exit } from "std/process";

let passed = 0;

function check(value: boolean, name: string): void {
	if (!value) {
		console.log("FAIL: " + name);
		exit(1);
	}
	passed += 1;
}

function emit(project: Project): Result<Vec<GeneratedFile>, string> {
	const graph = resolve(project);
	if (!graph.ok) return Result.err(graph.error);
	return gradleProject(graph.value, "/source with spaces", "/compiler's path/msc");
}

function render(targets: Vec<Target>): Result<Vec<GeneratedFile>, string> {
	return emit({ name: "Mobile", targets, plugins: [bundlePrefix("dev.ion")] });
}

function expectRendered(rendered: Result<Vec<GeneratedFile>, string>, message: string): void {
	if (rendered.ok) {
		check(false, "expected error: " + message);
	} else {
		check(rendered.error == message, message + " (got: " + rendered.error + ")");
	}
}

function expectError(targets: Vec<Target>, message: string): void {
	expectRendered(render(targets), message);
}

function file(files: Vec<GeneratedFile>, path: string): string {
	for (const generated of files) {
		if (generated.path == path) return generated.content;
	}
	check(false, "missing generated file " + path);
	return "";
}

const app = Target.androidApp("Mobile", "main.ms");
check(app.platform() == Platform.Android, "androidApp selects Android");
check(app.android.minSdk == 24 && app.android.compileSdk == 36 && app.android.targetSdk == 36, "SDK defaults");
check(app.android.ndkVersion == "28.0.13004108" && app.android.abi == "arm64-v8a", "NDK and ABI defaults");
check(app.android.javaVersion == 17, "Java default");
check(app.android.permissions.length == 0, "no declared permission by default");
check(app.deploymentTarget == "", "Android minimum lives only in android.minSdk");

const first = render([app]);
check(first.ok, "Android graph emits a Gradle project");
const second = render([app]);
if (first.ok && second.ok) {
	check(JSON.stringify(first.value) == JSON.stringify(second.value), "deterministic output");
	const files = first.value;
	let paths: Vec<string> = [];
	for (const generated of files) paths.push(generated.path);
	check(paths.join(",") == [
		"settings.gradle",
		"build.gradle",
		"gradle.properties",
		"gradle/wrapper/gradle-wrapper.properties",
		"app/build.gradle",
		"app/ionAssets.c",
		"app/proguard-rules.pro",
		"app/src/main/AndroidManifest.xml",
		"app/src/main/res/values/strings.xml",
		"app/src/main/java/dev/metascript/app/MainActivity.java",
		"app/src/main/java/dev/metascript/app/NativeApp.java",
	].join(","), "emitted file set: " + paths.join(","));
	check(nativeLibrary == "metascript", "stable native library name");

	const settings = file(files, "settings.gradle");
	check(settings.includes("rootProject.name = 'Mobile'") && settings.includes("include(':app')"), "settings names the project");
	check(settings.includes("def mscEntry = '/source with spaces/main.ms'"), "settings pins the entry");
	check(
		settings.includes("'check', mscEntry, '--os=android', '--cpu=arm64', \"-d:ionAndroidLibraries=${androidLibraries}\""),
		"settings reads the declared Android libraries from msc check",
	);
	check(settings.includes("if (!androidLibraries.isFile() || androidLibraries.readLines().any { !new File(it).isDirectory() }) {"), "msc check runs only without a usable library list");
	check(settings.includes("throw new GradleException(\"MetaScript: msc check failed"), "a failed check fails configuration");
	check(settings.includes("project(name).projectDir = new File(path)"), "a declared library is built in place");
	const root = file(files, "build.gradle");
	check(root.includes("id 'com.android.application' version '9.1.0' apply false"), "AGP pinned");
	check(root.includes("id 'com.android.library' version '9.1.0' apply false"), "library plugin pinned with the application");
	check(root.includes("rootProject.layout.buildDirectory.dir(\"androidLibraries/${name}\")"), "library build output stays in the project");
	check(root.includes("compileSdk = 36") && root.includes("minSdk = 24") && root.includes("JavaVersion.VERSION_17"), "libraries use the target's levels");
	check(root.includes("tasks.withType(JavaCompile)") && root.includes("\"apk/${variant}\").deleteDir()"), "library javac drops the variant's packages");
	const wrapper = file(files, "gradle/wrapper/gradle-wrapper.properties");
	check(wrapper.includes("gradle-9.3.1-bin.zip"), "Gradle pinned");
	check(wrapper.includes("distributionSha256Sum=b266d5ff6b90eada6dc3b20cb090e3731302e553a27c5d3e4df1f0d76beaff06"), "Gradle checksum pinned");

	const build = file(files, "app/build.gradle");
	check(build.includes("namespace = 'dev.metascript.app'"), "package-stable namespace");
	check(build.includes("applicationId = 'dev.ion.Mobile'"), "bundle identity is applicationId");
	check(build.includes("minSdk = 24") && build.includes("targetSdk = 36") && build.includes("compileSdk = 36"), "SDK levels");
	check(build.includes("ndkVersion = '28.0.13004108'") && build.includes("abiFilters 'arm64-v8a'"), "NDK and ABI");
	check(build.includes("JavaVersion.VERSION_17"), "Java level");
	check(build.includes("def mscCompiler = '/compiler\\'s path/msc'"), "compiler pinned and quoted");
	check(build.includes("def mscEntry = '/source with spaces/main.ms'"), "entry pinned");
	check(build.includes("'--os=android', '--cpu=arm64', '--app=lib'"), "msc shared-library target");
	check(build.includes("aarch64-linux-android${minSdk.get()}-clang"), "API-specific clang wrapper");
	check(build.includes("os.contains('windows') ? 'windows-x86_64'") && build.includes("name.endsWith('-clang') ? '.cmd' : '.exe'"), "Windows NDK tools resolve to their .cmd and .exe launchers");
	check(build.includes("addGeneratedSourceDirectory"), "native output is a generated jniLibs source");
	check(build.includes("upToDateWhen { false }"), "msc owns incremental identity");
	check(build.includes("\"-d:ionAndroidLibraries=${declared}\".toString()") && build.includes("if (libraries != includedLibraries.get()) {"), "the compile compares the declared libraries with the included ones");
	check(build.includes("ION_ANDROID_STORE_FILE") && build.includes("verifyReleaseSigning"), "release signing surface");
	check(build.includes("if (variant.buildType == 'release') dependsOn('verifyReleaseSigning')"), "signing refused before native release work");
	check(build.includes("profile {") && build.includes("initWith debug") && build.includes("matchingFallbacks = ['debug', 'release']"), "profile is a debug-signed build type");
	check(build.includes("release = variant.buildType in ['release', 'profile']") && build.includes("strip = variant.buildType == 'release'"), "profile optimises the library and keeps its symbols");
	check(build.includes("packagedOutputs.files.each { it.deleteDir() }"), "failed native build removes packaged variant output");
	check(build.includes("gradle.androidLibraries.each { implementation project(it) }"), "app depends on every declared library");
	check(build.includes("mapping = variant.artifacts.get(SingleArtifact.OBFUSCATION_MAPPING_FILE.INSTANCE)"), "Release checks R8's mapping");
	check(build.includes("R8 removed ${owner}, but ${implemented}"), "a removed JNI class fails the build");
	check(build.includes("tasks.matching { it.name in packaging }.configureEach { dependsOn nativeClasses }"), "packaging waits on the JNI class check");
	check(build.includes("layout.buildDirectory.dir(\"metascript/${variant.name}\")"), "per-variant msc work directory");
	check(!build.includes("externalNativeBuild") && !build.includes("CMake") && !build.replaceAll("'ionAssets.c'", "").includes(".c'"), "no native source inventory beyond the generated asset hand-off");

	const manifest = file(files, "app/src/main/AndroidManifest.xml");
	check(manifest.includes("android:name=\"dev.metascript.app.MainActivity\""), "manifest names the bootstrap activity");
	check(manifest.includes("android:configChanges=\""), "size changes reach the running activity");
	check(manifest.includes("android:launchMode=\"singleTask\""), "a new intent reaches the running activity");
	check(manifest.includes("<uses-permission android:name=\"android.permission.INTERNET\" />"), "the app may open network connections");
	check(manifest.split("<uses-permission ").length == 2, "no permission beyond INTERNET by default");
	check(manifest.includes("\t\tandroid:supportsRtl=\"true\"\n"), "the application follows a right-to-left locale");
	check(file(files, "app/src/main/res/values/strings.xml").includes("<string name=\"app_name\">Mobile</string>"), "label");
	const native = file(files, "app/src/main/java/dev/metascript/app/NativeApp.java");
	check(native.includes("package dev.metascript.app;") && native.includes("System.loadLibrary(\"metascript\")"), "JNI class loads the stable library");
	for (const method of ["start(FrameLayout root)", "resize(int width, int height)", "pause()", "resume()", "destroy()", "newIntent(Intent intent)",
		"permissionsResult(int requestCode, String[] permissions, int[] grantResults)", "activityResult(int requestCode, int resultCode, Intent data)"]) {
		check(native.includes("static native void " + method + ";"), "JNI method " + method);
	}
	const activity = file(files, "app/src/main/java/dev/metascript/app/MainActivity.java");
	check(activity.includes("new FrameLayout(this)") && activity.includes("NativeApp.start(root)"), "activity creates the root");
	check(activity.includes("NativeApp.newIntent(intent);"), "activity forwards a new intent");
	check(activity.includes("public final class MainActivity extends Activity {"), "the activity stays a platform Activity");
	check(activity.includes("\tpublic void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {\n\t\tsuper.onRequestPermissionsResult(requestCode, permissions, grantResults);\n\t\tNativeApp.permissionsResult(requestCode, permissions, grantResults);\n"), "activity forwards a permission result");
	check(activity.includes("\tprotected void onActivityResult(int requestCode, int resultCode, Intent data) {\n\t\tsuper.onActivityResult(requestCode, resultCode, data);\n\t\tNativeApp.activityResult(requestCode, resultCode, data);\n"), "activity forwards an activity result");
	check(activity.includes("root.setFocusableInTouchMode(true);") && activity.includes("root.setDescendantFocusability(ViewGroup.FOCUS_BEFORE_DESCENDANTS);"), "a blurred field hands focus to the root");
	check(file(files, "app/proguard-rules.pro").includes("-keep class dev.metascript.app.NativeApp"), "R8 keeps the JNI class");
}

const android = resolve({ name: "Mobile", targets: [app], plugins: [bundlePrefix("dev.ion")] });
if (android.ok) {
	const xcode = xcodeProject(android.value, "/source", "/compiler");
	check(!xcode.ok && xcode.error == "Xcode project cannot contain the Android target 'Mobile'", "Xcode refuses Android targets");
}
expectError([app, { ...app, name: "Other" }], "Android project holds exactly one application target; got 2: Mobile, Other");
expectError([app, Target.iosApp("Other", "main.ms")], "Android project cannot contain the iOS target 'Other'");
expectError([Target.iosApp("Mobile", "main.ms")], "Android project cannot contain the iOS target 'Mobile'");
expectError([{ ...app, deploymentTarget: "23.0" }], "Android target 'Mobile' sets deploymentTarget '23.0'; set android.minSdk instead");
expectError([{ ...app, android: { ...app.android, minSdk: 21 } }], "Android target 'Mobile' needs minSdk >= 23, got 21");
expectError([{ ...app, android: { ...app.android, targetSdk: 22 } }], "Android target 'Mobile' needs minSdk <= targetSdk <= compileSdk, got 24 <= 22 <= 36");
expectError([{ ...app, android: { ...app.android, compileSdk: 35 } }], "Android target 'Mobile' needs minSdk <= targetSdk <= compileSdk, got 24 <= 36 <= 35");
expectError([{ ...app, android: { ...app.android, abi: "x86_64" } }], "Android target 'Mobile' has unsupported ABI 'x86_64' (supported: arm64-v8a)");
expectError([{ ...app, android: { ...app.android, ndkVersion: "27.1.12297006" } }],
	"Android target 'Mobile' needs NDK 28 or newer for 16 KiB page alignment, got '27.1.12297006'");
expectError([{ ...app, android: { ...app.android, ndkVersion: "28" } }], "Android target 'Mobile' has malformed ndkVersion '28' (expected major.minor.build)");
expectError([{ ...app, android: { ...app.android, javaVersion: 11 } }], "Android target 'Mobile' needs Java 17 or newer, got 11");
for (const id of ["Mobile", "dev.1ion.Mobile", "dev..Mobile", "dev.ion-x.Mobile"]) {
	expectRendered(
		emit({ name: "Mobile", targets: [{ ...app, bundleId: id }], plugins: [] }),
		"Android target 'Mobile' has invalid applicationId '" + id + "'",
	);
}
function renderedPaths(project: Project): Vec<string> {
	let paths: Vec<string> = [];
	const graph = resolve(project);
	if (!graph.ok) return paths;
	const rendered = renderProjects(graph.value, "/source", "/msc", "tooling/generator");
	if (rendered.ok) for (const generated of rendered.value) paths.push(generated.path);
	return paths;
}

function mixedProject(): void {
	const graph = resolve({ name: "Mobile", targets: [app, Target.iosApp("Tablet", "main.ms")], plugins: [bundlePrefix("dev.ion")] });
	if (!graph.ok) {
		check(false, "one project describes an Android and an iOS target: " + graph.error);
		return;
	}
	const rendered = renderProjects(graph.value, "/source", "/msc", "tooling/generator");
	if (!rendered.ok) {
		check(false, "an Android and an iOS target render together: " + rendered.error);
		return;
	}
	let paths: Vec<string> = [];
	for (const generated of rendered.value) paths.push(generated.path);
	for (const expected of ["Mobile.xcodeproj/project.pbxproj", "IonMain.m", "app/src/main/AndroidManifest.xml", "settings.gradle"]) {
		check(paths.includes(expected), "the mixed project writes " + expected);
	}
	check(!file(rendered.value, "Mobile.xcodeproj/project.pbxproj").includes("Android"), "the Xcode project leaves the Android target out");
	check(file(rendered.value, "Tablet-Info.plist").includes("<key>CADisableMinimumFrameDurationOnPhone</key>\n\t<true/>"),
		"an iOS target lifts ProMotion's 60 Hz cap without listing the key");
	const desk = renderedPaths({ name: "Desk", targets: [Target.app("Desk", "main.ms")], plugins: [bundlePrefix("dev.ion")] });
	check(desk.includes("Desk.xcodeproj/project.pbxproj") && !desk.includes("Desk-Info.plist"), "a macOS target without Info.plist keys writes no plist");
}

function infoPlistKeys(): void {
	const tablet: Target = { ...Target.iosApp("Tablet", "main.ms"), infoPlist: [plistBoolean("UIFileSharingEnabled", true), plistString("NSCameraUsageDescription", "Scan <codes> & more")] };
	const graph = resolve({ name: "Mobile", targets: [tablet], plugins: [bundlePrefix("dev.ion")] });
	if (!graph.ok) {
		check(false, "a target with Info.plist keys resolves: " + graph.error);
		return;
	}
	const rendered = renderProjects(graph.value, "/source", "/msc", "tooling/generator");
	if (!rendered.ok) {
		check(false, "a target with Info.plist keys renders: " + rendered.error);
		return;
	}
	const plist = file(rendered.value, "Tablet-Info.plist");
	check(plist.includes("<key>UIFileSharingEnabled</key>\n\t<true/>"), "a boolean key is written as <true/>");
	check(plist.includes("<string>Scan &lt;codes&gt; &amp; more</string>"), "a string value is escaped");
	check(file(rendered.value, "Mobile.xcodeproj/project.pbxproj").includes("INFOPLIST_FILE = \"Tablet-Info.plist\"; "), "the target names its plist");
	const optOut = resolve({ name: "Mobile", targets: [{ ...tablet, infoPlist: [plistBoolean("CADisableMinimumFrameDurationOnPhone", false)] }], plugins: [bundlePrefix("dev.ion")] });
	if (!optOut.ok) {
		check(false, "an opted-out target resolves: " + optOut.error);
		return;
	}
	const optOutRendered = renderProjects(optOut.value, "/source", "/msc", "tooling/generator");
	check(optOutRendered.ok && file(optOutRendered.value, "Tablet-Info.plist").endsWith("<key>CADisableMinimumFrameDurationOnPhone</key>\n\t<false/>\n</dict>\n</plist>\n"),
		"an app's own CADisableMinimumFrameDurationOnPhone replaces the default");
	const twice = resolve({ name: "Mobile", targets: [{ ...tablet, infoPlist: [plistBoolean("A", true), plistBoolean("A", false)] }], plugins: [bundlePrefix("dev.ion")] });
	if (!twice.ok) {
		check(false, "a duplicate key resolves: " + twice.error);
		return;
	}
	const refused = renderProjects(twice.value, "/source", "/msc", "tooling/generator");
	check(!refused.ok && refused.error == "target 'Tablet' sets Info.plist key 'A' twice", "a key set twice is refused");
}
infoPlistKeys();
function statusBarDeclared(): void {
	const pbx = (target: Target): string => {
		const graph = resolve({ name: "Mobile", targets: [target], plugins: [bundlePrefix("dev.ion")] });
		if (!graph.ok) return "resolve: " + graph.error;
		const rendered = renderProjects(graph.value, "/source", "/msc", "tooling/generator");
		return rendered.ok ? file(rendered.value, "Mobile.xcodeproj/project.pbxproj") : "render: " + rendered.error;
	};
	const tablet = Target.iosApp("Tablet", "main.ms");
	const light = pbx({ ...tablet, statusBar: { style: StatusBarStyle.Light, hidden: true } });
	check(light.includes("-d:statusBarLight -d:statusBarHidden "), "a light, hidden status bar is built in as defines");
	check(light.includes("INFOPLIST_KEY_UIStatusBarStyle = UIStatusBarStyleLightContent; INFOPLIST_KEY_UIStatusBarHidden = YES; "), "and written to Info.plist for launch");
	const dark = pbx({ ...tablet, statusBar: { style: StatusBarStyle.Dark, hidden: false } });
	check(dark.includes("-d:statusBarDark ") && dark.includes("UIStatusBarStyleDarkContent") && !dark.includes("statusBarHidden"), "a dark status bar");
	const plain = pbx(tablet);
	check(!plain.includes("-d:statusBar") && !plain.includes("UIStatusBar"), "the default status bar adds nothing");
	const graph = resolve({ name: "Desk", targets: [{ ...Target.app("Desk", "main.ms"), statusBar: { style: StatusBarStyle.Light, hidden: false } }], plugins: [bundlePrefix("dev.ion")] });
	check(!graph.ok && graph.error == "statusBar of 'Desk' applies to iOS targets only", "a macOS status bar is refused" + (graph.ok ? "" : ": " + graph.error));
}
statusBarDeclared();
function orientationDeclared(): void {
	const files = (target: Target): Vec<GeneratedFile> => {
		const graph = resolve({ name: "Mobile", targets: [target], plugins: [bundlePrefix("dev.ion")] });
		if (!graph.ok) return [];
		const rendered = renderProjects(graph.value, "/source", "/msc", "tooling/generator");
		return rendered.ok ? rendered.value : [];
	};
	const both = "UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight";
	const phone = Target.iosApp("Phone", "main.ms");
	const plain = file(files(phone), "Mobile.xcodeproj/project.pbxproj");
	check(plain.includes("INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone = \"UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown " + both + "\"; ") &&
		!plain.includes("UIRequiresFullScreen"), "an iOS target turns to all four orientations by default");
	const wide = file(files({ ...phone, orientation: Orientation.Landscape }), "Mobile.xcodeproj/project.pbxproj");
	check(wide.includes("INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone = \"" + both + "\"; INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad = \"" + both + "\"; INFOPLIST_KEY_UIRequiresFullScreen = YES; "),
		"a landscape iOS target lists both landscapes and runs full screen on iPad");
	const tall = file(files({ ...phone, orientation: Orientation.Portrait }), "Mobile.xcodeproj/project.pbxproj");
	check(tall.includes("_iPhone = \"UIInterfaceOrientationPortrait\"; ") && tall.includes("_iPad = \"UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown\"; "),
		"a portrait iOS target");
	const droid = Target.androidApp("Droid", "main.ms");
	check(!file(files(droid), "app/src/main/AndroidManifest.xml").includes("screenOrientation"), "an Android target turns freely by default");
	check(file(files({ ...droid, orientation: Orientation.Landscape }), "app/src/main/AndroidManifest.xml").includes("android:screenOrientation=\"sensorLandscape\""),
		"a landscape Android target is sensorLandscape");
	check(file(files({ ...droid, orientation: Orientation.Portrait }), "app/src/main/AndroidManifest.xml").includes("android:screenOrientation=\"sensorPortrait\""),
		"a portrait Android target is sensorPortrait");
	const graph = resolve({ name: "Desk", targets: [{ ...Target.app("Desk", "main.ms"), orientation: Orientation.Landscape }], plugins: [bundlePrefix("dev.ion")] });
	check(!graph.ok && graph.error == "orientation of 'Desk' applies to iOS and Android targets only", "a macOS orientation is refused" + (graph.ok ? "" : ": " + graph.error));
}
orientationDeclared();
function systemGesturesDeclared(): void {
	const files = (target: Target): Vec<GeneratedFile> => {
		const graph = resolve({ name: "Mobile", targets: [target], plugins: [bundlePrefix("dev.ion")] });
		if (!graph.ok) return [];
		const rendered = renderProjects(graph.value, "/source", "/msc", "tooling/generator");
		return rendered.ok ? rendered.value : [];
	};
	const refused = (target: Target): string => {
		const graph = resolve({ name: "Mobile", targets: [target], plugins: [bundlePrefix("dev.ion")] });
		return graph.ok ? "resolved" : graph.error;
	};
	const phone = Target.iosApp("Phone", "main.ms");
	const plain = file(files(phone), "Phone-Info.plist");
	check(!plain.includes("VoidDeferredSystemGestureEdges") && !plain.includes("VoidHomeIndicatorAutoHidden"), "an iOS target defers no edge by default");
	const deferred = files({ ...phone, systemGestures: { deferredEdges: [ScreenEdge.Bottom, ScreenEdge.Left, ScreenEdge.Right], homeIndicatorAutoHidden: true, immersive: false } });
	const plist = file(deferred, "Phone-Info.plist");
	check(plist.includes("\t<key>VoidDeferredSystemGestureEdges</key>\n\t<array>\n\t\t<string>bottom</string>\n\t\t<string>left</string>\n\t\t<string>right</string>\n\t</array>\n"),
		"deferred edges are an Info.plist array in the order given");
	check(plist.includes("\t<key>VoidHomeIndicatorAutoHidden</key>\n\t<true/>\n"), "an auto-hidden home indicator is an Info.plist boolean");
	const edgesOnly = files({ ...phone, infoPlist: [], systemGestures: { deferredEdges: [ScreenEdge.Bottom], homeIndicatorAutoHidden: false, immersive: false } });
	check(file(edgesOnly, "Mobile.xcodeproj/project.pbxproj").includes("INFOPLIST_FILE = "), "deferred edges alone make the target carry its Info.plist");
	const droid = Target.androidApp("Droid", "main.ms");
	check(!file(files(droid), "app/src/main/java/dev/metascript/app/MainActivity.java").includes("immersive"), "an Android target keeps its system bars by default");
	const activity = file(files({ ...droid, systemGestures: { deferredEdges: [], homeIndicatorAutoHidden: false, immersive: true } }), "app/src/main/java/dev/metascript/app/MainActivity.java");
	check(activity.includes("public void onWindowFocusChanged(boolean hasFocus) {") && activity.includes("bars.hide(android.view.WindowInsets.Type.systemBars());") &&
		activity.includes("BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE") && activity.includes("SYSTEM_UI_FLAG_IMMERSIVE_STICKY"),
		"an immersive Android activity hides the system bars on focus, transient by swipe");
	const edgesOnDroid: SystemGestures = { deferredEdges: [ScreenEdge.Bottom], homeIndicatorAutoHidden: false, immersive: false };
	check(refused({ ...droid, systemGestures: edgesOnDroid }) == "systemGestures.deferredEdges and homeIndicatorAutoHidden of 'Droid' apply to iOS targets only", "deferred edges on Android are refused");
	check(refused({ ...phone, systemGestures: { deferredEdges: [], homeIndicatorAutoHidden: false, immersive: true } }) == "systemGestures.immersive of 'Phone' applies to Android targets only", "immersive on iOS is refused");
	check(refused({ ...phone, systemGestures: { deferredEdges: [ScreenEdge.Left, ScreenEdge.Left], homeIndicatorAutoHidden: false, immersive: false } }) == "systemGestures.deferredEdges of 'Phone' names an edge twice", "an edge named twice is refused");
}
systemGesturesDeclared();
function urlSchemesDeclared(): void {
	const rendered = (target: Target): Result<Vec<GeneratedFile>, string> => {
		const graph = resolve({ name: "Mobile", targets: [target], plugins: [bundlePrefix("dev.ion")] });
		if (!graph.ok) return Result.err(graph.error);
		return renderProjects(graph.value, "/source", "/msc", "tooling/generator");
	};
	const tablet = rendered({ ...Target.iosApp("Tablet", "main.ms"), urlSchemes: ["neonnav", "neon-nav.v2"] });
	if (!tablet.ok) {
		check(false, "an iOS target with URL schemes renders: " + tablet.error);
		return;
	}
	check(file(tablet.value, "Tablet-Info.plist").includes("<key>CFBundleURLTypes</key>\n\t<array>\n\t\t<dict>\n\t\t\t<key>CFBundleURLName</key>\n\t\t\t<string>dev.ion.Tablet</string>\n\t\t\t<key>CFBundleURLSchemes</key>\n\t\t\t<array>\n\t\t\t\t<string>neonnav</string>\n\t\t\t\t<string>neon-nav.v2</string>\n"), "URL schemes become one CFBundleURLTypes entry");
	check(file(tablet.value, "Mobile.xcodeproj/project.pbxproj").includes("INFOPLIST_FILE = \"Tablet-Info.plist\"; "), "a target with URL schemes names its plist");
	const desk = rendered({ ...Target.app("Desk", "main.ms"), urlSchemes: ["desk"] });
	check(desk.ok && file(desk.value, "Desk-Info.plist").includes("<string>desk</string>"), "a macOS target declares its scheme too");
	const phone = rendered({ ...app, urlSchemes: ["neonnav"] });
	check(phone.ok && file(phone.value, "app/src/main/AndroidManifest.xml").includes("\t\t\t<intent-filter>\n\t\t\t\t<action android:name=\"android.intent.action.VIEW\" />\n\t\t\t\t<category android:name=\"android.intent.category.DEFAULT\" />\n\t\t\t\t<category android:name=\"android.intent.category.BROWSABLE\" />\n\t\t\t\t<data android:scheme=\"neonnav\" />\n\t\t\t</intent-filter>\n\t\t</activity>"), "an Android target gets a VIEW filter for its scheme");
	const plain = rendered(app);
	check(plain.ok && !file(plain.value, "app/src/main/AndroidManifest.xml").includes("BROWSABLE"), "no scheme, no VIEW filter");
	for (const bad of ["", "1nav", "nav://", "na v"]) {
		const refused = rendered({ ...Target.iosApp("Tablet", "main.ms"), urlSchemes: [bad] });
		check(!refused.ok && refused.error == "invalid URL scheme for 'Tablet': '" + bad + "'", "scheme '" + bad + "' is refused");
	}
	const twice = rendered({ ...Target.iosApp("Tablet", "main.ms"), urlSchemes: ["a", "a"] });
	check(!twice.ok && twice.error == "URL scheme 'a' of 'Tablet' is declared twice", "a scheme declared twice is refused");
	const windows = rendered({ ...Target.windowsApp("Win", "main.ms"), urlSchemes: ["win"] });
	check(!windows.ok && windows.error == "urlSchemes of 'Win' apply to macOS, iOS and Android targets only", "a Windows scheme is refused");
	const clash = rendered({ ...Target.iosApp("Tablet", "main.ms"), urlSchemes: ["a"], infoPlist: [plistString("CFBundleURLTypes", "x")] });
	check(!clash.ok && clash.error == "target 'Tablet' sets Info.plist key 'CFBundleURLTypes' twice", "a raw CFBundleURLTypes beside urlSchemes is refused");
}
urlSchemesDeclared();
function displayNameDeclared(): void {
	const rendered = (target: Target): Result<Vec<GeneratedFile>, string> => {
		const graph = resolve({ name: "Mobile", targets: [target], plugins: [bundlePrefix("dev.ion")] });
		if (!graph.ok) return Result.err(graph.error);
		return renderProjects(graph.value, "/source", "/msc", "tooling/generator");
	};
	const game = rendered({ ...Target.mobileApp("UnderRealm", "main.ms"), displayName: "Under Realm" });
	if (!game.ok) {
		check(false, "a target with a display name renders: " + game.error);
		return;
	}
	const pbx = file(game.value, "Mobile.xcodeproj/project.pbxproj");
	check(pbx.includes("INFOPLIST_KEY_CFBundleDisplayName = \"Under Realm\";"), "iOS shows the display name");
	check(pbx.includes("PRODUCT_NAME = \"UnderRealm\";") && pbx.includes("PRODUCT_BUNDLE_IDENTIFIER = \"dev.ion.UnderRealm\";"), "the product and the identity keep the target name");
	check(file(game.value, "app/src/main/res/values/strings.xml").includes("<string name=\"app_name\">Under Realm</string>"), "Android shows the display name");
	const strings = (displayName: string): string => {
		const phone = rendered({ ...app, displayName });
		return phone.ok ? file(phone.value, "app/src/main/res/values/strings.xml") : phone.error;
	};
	check(strings("Don't \"Stop\" \\ & <Go>").includes(">Don\\'t \\\"Stop\\\" \\\\ &amp; &lt;Go&gt;</string>"), "an Android display name keeps its quotes and backslashes");
	check(strings("@home").includes(">\\@home</string>"), "an Android display name is no resource reference");
	for (const bad of [" Under", "Under\nRealm", "$(SRCROOT)", "${HOME}"]) {
		const refused = rendered({ ...app, displayName: bad });
		check(!refused.ok && refused.error == "invalid displayName of 'Mobile': '" + bad + "'", "the display name '" + bad + "' is refused");
	}
	const raw = rendered({ ...Target.iosApp("Tablet", "main.ms"), infoPlist: [plistString("CFBundleDisplayName", "x")] });
	check(!raw.ok && raw.error == "target 'Tablet' sets Info.plist key 'CFBundleDisplayName', which Xcode takes from its build setting: use displayName", "a raw CFBundleDisplayName is refused");
}
displayNameDeclared();
function permissionsDeclared(): void {
	const declared = render([{ ...app, android: { ...app.android, permissions: ["android.permission.CAMERA", "android.permission.INTERNET", "com.example.permission.C2D_MESSAGE"] } }]);
	if (!declared.ok) {
		check(false, "an Android target with permissions renders: " + declared.error);
		return;
	}
	check(file(declared.value, "app/src/main/AndroidManifest.xml").includes(
		"<manifest xmlns:android=\"http://schemas.android.com/apk/res/android\">\n" +
		"\t<uses-permission android:name=\"android.permission.INTERNET\" />\n" +
		"\t<uses-permission android:name=\"android.permission.CAMERA\" />\n" +
		"\t<uses-permission android:name=\"com.example.permission.C2D_MESSAGE\" />\n" +
		"\t<application\n"), "declared permissions follow INTERNET, which is written once");
	for (const bad of ["CAMERA", "", "android.permission.", "android.permission.CAMERA\" />", "1android.permission.CAMERA"]) {
		expectError([{ ...app, android: { ...app.android, permissions: [bad] } }],
			"Android target 'Mobile' has invalid permission '" + bad + "' (expected a full name such as android.permission.CAMERA)");
	}
	expectError([{ ...app, android: { ...app.android, permissions: ["android.permission.CAMERA", "android.permission.CAMERA"] } }],
		"Android target 'Mobile' declares permission 'android.permission.CAMERA' twice");
}
permissionsDeclared();
function swiftSourcesDeclared(): void {
	const rendered = (targets: Vec<Target>): Result<Vec<GeneratedFile>, string> => {
		const graph = resolve({ name: "Mobile", targets, plugins: [bundlePrefix("dev.ion")] });
		if (!graph.ok) return Result.err(graph.error);
		return renderProjects(graph.value, "/source", "/msc", "tooling/generator");
	};
	const tablet: Target = { ...Target.iosApp("Tablet", "main.ms"), swiftSources: ["native/value.swift"] };
	const built = rendered([tablet]);
	if (!built.ok) {
		check(false, "an iOS target with Swift sources renders: " + built.error);
		return;
	}
	const pbx = file(built.value, "Mobile.xcodeproj/project.pbxproj");
	check(pbx.includes("name = \"TabletSwift\"; productName = \"TabletSwift\"; productType = \"com.apple.product-type.library.static\";"), "the Swift sources become a static library target");
	check(pbx.includes("isa = PBXSourcesBuildPhase;") && pbx.includes("lastKnownFileType = sourcecode.swift; path = \"/source/native/value.swift\";"), "the library compiles the Swift file");
	check(pbx.includes("--link=$BUILT_PRODUCTS_DIR/libTabletSwift.a"), "msc links the library");
	check(pbx.includes("-L\\\\\\\"$SDKROOT/usr/lib/swift\\\\\\\""), "the Swift search paths are quoted for msc");
	check(pbx.includes("rm -f \\\"$BUILT_PRODUCTS_DIR/Tablet.app/Tablet\\\""), "a failed Swift build removes the app's executable first");
	const plain = rendered([Target.iosApp("Tablet", "main.ms")]);
	check(plain.ok && !file(plain.value, "Mobile.xcodeproj/project.pbxproj").includes("PBXSourcesBuildPhase"), "no Swift, no Sources phase");
	const desk = rendered([{ ...Target.app("Desk", "main.ms"), swiftSources: ["a.swift"] }]);
	check(!desk.ok && desk.error == "swiftSources of 'Desk' apply to iOS targets only", "a macOS target with Swift is refused");
	const header = rendered([{ ...tablet, swiftSources: ["native/value.h"] }]);
	check(!header.ok && header.error == "Swift source of 'Tablet' must end in .swift: native/value.h", "a non-Swift source is refused");
	const clash = rendered([tablet, Target.iosApp("TabletSwift", "main.ms")]);
	check(!clash.ok && clash.error == "the Swift library of 'Tablet' would be named 'TabletSwift', which another target already is", "a target named like the Swift library is refused");
}
swiftSourcesDeclared();
mixedProject();
function oneTargetOnBothPhones(): void {
	const game: Target = {
		...Target.mobileApp("UnderRealm", "src/mobile.ms"),
		assets: ["assets"],
		developmentTeam: "TEAM123456",
		orientation: Orientation.Landscape,
		systemGestures: { deferredEdges: [ScreenEdge.Bottom], homeIndicatorAutoHidden: false, immersive: true },
	};
	const describe = (target: Target): Project => ({ name: "UnderRealm", targets: [target], plugins: [bundlePrefix("dev.underrealm")] });
	const graph = resolve(describe(game));
	if (!graph.ok) {
		check(false, "one target with two destinations resolves: " + graph.error);
		return;
	}
	check(graph.value.identities.length == 1, "both platforms share one bundle identity");
	const rendered = renderProjects(graph.value, "/source", "/msc", "tooling/generator");
	if (!rendered.ok) {
		check(false, "one target renders for both platforms: " + rendered.error);
		return;
	}
	const pbx = file(rendered.value, "UnderRealm.xcodeproj/project.pbxproj");
	const gradle = file(rendered.value, "app/build.gradle");
	const activity = file(rendered.value, "app/src/main/java/dev/metascript/app/MainActivity.java");
	const plist = file(rendered.value, "UnderRealm-Info.plist");
	check(pbx.includes("PRODUCT_NAME = \"UnderRealm\"") && pbx.includes("PRODUCT_BUNDLE_IDENTIFIER = \"dev.underrealm.UnderRealm\""), "iOS takes the shared name and identity");
	check(pbx.includes("IPHONEOS_DEPLOYMENT_TARGET = \"15.0\"") && pbx.includes("DEVELOPMENT_TEAM = \"TEAM123456\""), "iOS takes its own fields");
	check(gradle.includes("applicationId = 'dev.underrealm.UnderRealm'"), "Android takes the shared identity");
	check(file(rendered.value, "app/src/main/res/values/strings.xml").includes("<string name=\"app_name\">UnderRealm</string>"), "Android takes the shared name");
	check(gradle.includes("def ionAssetPlacements = ['assets': '/source/assets']"), "Android copies the shared asset once");
	check(pbx.split("isa = PBXBuildFile; ").length == 2, "Xcode copies the shared asset once");
	check(pbx.includes("UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight") &&
		file(rendered.value, "app/src/main/AndroidManifest.xml").includes("android:screenOrientation=\"sensorLandscape\""), "both platforms take the shared orientation");
	check(plist.includes("<key>VoidDeferredSystemGestureEdges</key>\n\t<array>\n\t\t<string>bottom</string>"), "iOS takes its deferred edges");
	check(activity.includes("BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE"), "Android takes immersive");

	const refuse = (target: Target, message: string): void => {
		const refused = resolve(describe(target));
		check(!refused.ok && refused.error == message, message);
	};
	refuse({ ...game, destinations: [] }, "target 'UnderRealm' has no destinations");
	refuse({ ...game, destinations: [Platform.Ios, Platform.Ios] }, "target 'UnderRealm' names the destination iOS twice");
	refuse({ ...game, destinations: [Platform.Ios] }, "systemGestures.immersive of 'UnderRealm' applies to Android targets only");
	const twins = resolve({ name: "UnderRealm", targets: [Target.iosApp("UnderRealm", "main.ms"), Target.androidApp("UnderRealm", "main.ms")], plugins: [bundlePrefix("dev.underrealm")] });
	check(!twins.ok && twins.error == "the target 'UnderRealm' is declared multiple times", "two targets still cannot share a name");
}
oneTargetOnBothPhones();
function androidAssets(): void {
	const graph = resolve({ name: "Mobile", targets: [{ ...app, assets: ["assets/font.ttf", "src"] }], plugins: [bundlePrefix("dev.ion")] });
	if (!graph.ok) {
		check(false, "an Android target with assets resolves: " + graph.error);
		return;
	}
	const rendered = gradleProject(graph.value, "/source", "/msc");
	if (!rendered.ok) {
		check(false, "an Android target with assets renders: " + rendered.error);
		return;
	}
	const gradle = file(rendered.value, "app/build.gradle");
	check(gradle.includes("def ionAssetPlacements = ['assets/font.ttf': '/source/assets/font.ttf', 'src': '/source/src']"), "the build lists every asset by destination");
	check(gradle.includes("variant.sources.assets.addGeneratedSourceDirectory(assets)"), "the copied assets are the variant's assets");
	check(gradle.includes("\"--link=${assetsObject}\".toString(), '--passL=-landroid'"), "the native library links the asset hand-off");
	check(file(rendered.value, "app/src/main/java/dev/metascript/app/MainActivity.java").includes("NativeApp.assets(getAssets(), getApplicationInfo().dataDir);\n\t\tFrameLayout root"), "the activity hands its AssetManager and data directory over before start");
	check(file(rendered.value, "app/ionAssets.c").includes("Java_dev_metascript_app_NativeApp_assets(JNIEnv *env, jclass cls, jobject assets, jstring dataDir)"), "the generated C implements the native method");
}
androidAssets();
function assetsUnderAnotherName(): void {
	const game: Target = { ...Target.mobileApp("Game", "main.ms"), assets: ["index.html", { source: "out/mobile/assets", destination: "assets" }, { source: "web/build", destination: "www" }] };
	const describe = (target: Target): Project => ({ name: "Game", targets: [target], plugins: [bundlePrefix("dev.ion")] });
	const graph = resolve(describe(game));
	if (!graph.ok) {
		check(false, "an asset with its own destination resolves: " + graph.error);
		return;
	}
	const rendered = renderProjects(graph.value, "/source", "/msc", "tooling/generator");
	if (!rendered.ok) {
		check(false, "an asset with its own destination renders: " + rendered.error);
		return;
	}
	check(file(rendered.value, "app/build.gradle").includes("def ionAssetPlacements = ['index.html': '/source/index.html', 'assets': '/source/out/mobile/assets', 'www': '/source/web/build']"), "Android places each asset at its destination");
	const pbx = file(rendered.value, "Game.xcodeproj/project.pbxproj");
	check(pbx.includes("path = \"/source/out/mobile/assets\"; sourceTree = \"<absolute>\""), "Xcode copies a source that already has the destination's name");
	check(pbx.includes("$UNLOCALIZED_RESOURCES_FOLDER_PATH\\\"/'www'\\nrm -rf \\\"$to\\\"\\nditto '/source/web/build'"), "Xcode copies a renamed source with ditto");
	check(!pbx.includes("path = \"/source/web/build\""), "a renamed source is in no copy phase");
	const outside = resolve(describe({ ...game, assets: [{ source: "a.txt", destination: "../b.txt" }] }));
	check(!outside.ok && outside.error == "destination of asset 'a.txt' of 'Game' must be a relative path inside the bundle: ../b.txt", "a destination outside the bundle is refused");
	const clash = resolve(describe({ ...game, assets: ["a.txt", { source: "b.txt", destination: "a.txt" }] }));
	check(!clash.ok && clash.error == "file conflict for 'Game': manifest places 'a.txt' at Resources 'a.txt', manifest places 'b.txt' at Resources 'a.txt'", "two sources for one destination are refused");
}
assetsUnderAnotherName();
function definesReachEveryBuild(): void {
	const game: Target = { ...Target.mobileApp("Game", "main.ms"), defines: ["voidProfiler=false", "production"] };
	const describe = (target: Target): Project => ({ name: "Game", targets: [target], plugins: [bundlePrefix("dev.ion")] });
	const graph = resolve(describe(game));
	if (!graph.ok) {
		check(false, "a target with defines resolves: " + graph.error);
		return;
	}
	const rendered = renderProjects(graph.value, "/source", "/msc", "tooling/generator");
	if (!rendered.ok) {
		check(false, "a target with defines renders: " + rendered.error);
		return;
	}
	check(file(rendered.value, "Game.xcodeproj/project.pbxproj").includes(" '-d:voidProfiler=false' '-d:production' \\\"--output=$output\\\""), "the iOS build passes each define");
	check(file(rendered.value, "settings.gradle").includes("def mscDefines = ['-d:voidProfiler=false', '-d:production']") &&
		file(rendered.value, "settings.gradle").includes("'--no-color', *mscDefines)"), "the Android library check passes the defines");
	const app = file(rendered.value, "app/build.gradle");
	check(app.includes("def mscDefines = ['-d:voidProfiler=false', '-d:production']") && app.includes("command += defines.get()") && app.includes("defines = mscDefines"), "the Android build passes the defines");
	const desk = resolve(describe({ ...Target.app("Game", "main.ms"), defines: ["note=it's"] }));
	const deskRendered: Result<Vec<GeneratedFile>, string> = desk.ok ? renderProjects(desk.value, "/source", "/msc", "tooling/generator") : Result.err(desk.error);
	check(deskRendered.ok && file(deskRendered.value, "Game.xcodeproj/project.pbxproj").includes("--cc=clang '-d:note=it'\\\"'\\\"'s' --output"), "the macOS build quotes a define");
	const refuse = (defines: Vec<string>, message: string): void => {
		const refused = resolve(describe({ ...game, defines }));
		check(!refused.ok && refused.error == message, message);
	};
	refuse(["a b"], "invalid define for 'Game': 'a b' (expected name or name=value)");
	refuse(["=1"], "invalid define for 'Game': '=1' (expected name or name=value)");
	refuse(["production", "production=false"], "define 'production' of 'Game' is set twice");
	refuse(["statusBarHidden"], "define 'statusBarHidden' of 'Game' is set by the generator");
}
definesReachEveryBuild();
function appIcon(): void {
	const layered = (foreground: string, background: string, monochrome: string): Target => {
		const game = Target.mobileApp("Game", "main.ms");
		return { ...game, icon: "icon/app.png", android: { ...game.android, adaptiveIcon: { foreground, background, monochrome } } };
	};
	const describe = (target: Target): Project => ({ name: "Game", targets: [target], plugins: [bundlePrefix("dev.ion")] });
	const rendered = (target: Target): Vec<GeneratedFile> => {
		const graph = resolve(describe(target));
		const files: Result<Vec<GeneratedFile>, string> = graph.ok ? renderProjects(graph.value, "/source", "/msc", "tooling/generator") : Result.err(graph.error);
		if (files.ok) return files.value;
		check(false, "a target with an icon renders: " + files.error);
		return [];
	};
	const plain = rendered({ ...Target.mobileApp("Game", "main.ms"), icon: "icon/app.png" });
	const pbx = file(plain, "Game.xcodeproj/project.pbxproj");
	check(pbx.split("ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon; ").length == 3, "both iOS configurations name the icon");
	check(pbx.includes("isa = PBXResourcesBuildPhase;") && pbx.includes("lastKnownFileType = folder.assetcatalog; path = \"Game-Assets.xcassets\"; sourceTree = \"<group>\""), "Xcode compiles the icon's catalog");
	check(file(plain, "Game-Assets.xcassets/AppIcon.appiconset/Contents.json").includes("\"filename\": \"AppIcon.png\", \"idiom\": \"universal\", \"platform\": \"ios\", \"size\": \"1024x1024\""), "one image serves every iOS size");
	check(file(plain, "app/src/main/AndroidManifest.xml").includes("android:icon=\"@mipmap/ic_launcher\""), "the Android application names the icon");
	const adaptive = "app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml";
	const values = "app/src/main/res/values/icon.xml";
	check(file(plain, adaptive).includes("<inset android:drawable=\"@mipmap/app_icon\" android:inset=\"16.67%\" />") && !file(plain, adaptive).includes("monochrome"), "the icon fills the visible part of the adaptive icon");
	check(file(plain, values).includes("<item type=\"mipmap\" name=\"ic_launcher\">@mipmap/app_icon</item>") && file(plain, values).includes(">#FFFFFF</color>"), "Android below 8 shows the icon itself");
	const layers = rendered(layered("icon/front.png", "#0C0705", "icon/mono.png"));
	check(file(layers, adaptive).includes("<foreground android:drawable=\"@mipmap/ic_launcher_foreground\" />") && !file(layers, adaptive).includes("inset"), "a declared foreground is a whole layer");
	check(file(layers, adaptive).includes("<monochrome android:drawable=\"@mipmap/ic_launcher_monochrome\" />"), "a declared monochrome is a layer");
	check(file(layers, values).includes("<color name=\"ic_launcher_background\">#0C0705</color>"), "the declared background colour");
	const none = rendered(Target.mobileApp("Game", "main.ms"));
	check(!none.some((generated) => generated.path.includes("Assets.xcassets") || generated.path.includes("mipmap") || generated.path == values) &&
		!file(none, "Game.xcodeproj/project.pbxproj").includes("APPICON") && !file(none, "app/src/main/AndroidManifest.xml").includes("android:icon"), "a target without an icon generates none of it");
	const refuse = (target: Target, message: string): void => {
		const refused = resolve(describe(target));
		check(!refused.ok && refused.error == message, message + (refused.ok ? "" : " (got: " + refused.error + ")"));
	};
	refuse({ ...layered("", "#0C0705", ""), icon: "" }, "android.adaptiveIcon of 'Game' needs the target's icon");
	refuse({ ...layered("", "#FFFFFF", "icon/mono.png"), icon: "" }, "android.adaptiveIcon of 'Game' needs the target's icon");
	refuse({ ...Target.app("Game", "main.ms"), icon: "icon/app.png" }, "icon of 'Game' applies to iOS and Android targets only");
	refuse({ ...Target.windowsApp("Game", "main.ms"), icon: "icon/app.png" }, "icon of 'Game' applies to iOS and Android targets only");
	refuse({ ...layered("", "#FFFFFF", ""), icon: "../app.png" }, "icon image of 'Game' must be a relative path inside the source directory: ../app.png");
	for (const color of ["red", "#12", "#GGGGGG", "0C0705", "#0C07050"]) {
		refuse(layered("", color, ""), "android.adaptiveIcon.background of 'Game' must be #RGB, #ARGB, #RRGGBB or #AARRGGBB, got '" + color + "'");
	}
}
appIcon();
function splashScreen(): void {
	const opened = (target: Target, backgroundColor: string, image: string, imageWidth: int32): Target => ({ ...target, splash: { backgroundColor, image, imageWidth } });
	const mobile = Target.mobileApp("Game", "main.ms");
	const describe = (target: Target): Project => ({ name: "Game", targets: [target], plugins: [bundlePrefix("dev.ion")] });
	const rendered = (target: Target): Vec<GeneratedFile> => {
		const graph = resolve(describe(target));
		const files: Result<Vec<GeneratedFile>, string> = graph.ok ? renderProjects(graph.value, "/source", "/msc", "tooling/generator") : Result.err(graph.error);
		if (files.ok) return files.value;
		check(false, "a target with a splash renders: " + files.error);
		return [];
	};
	const project = "Game.xcodeproj/project.pbxproj";
	const manifest = "app/src/main/AndroidManifest.xml";
	const game = opened(mobile, "#0C0705", "logo.png", 144);
	const files = rendered(game);
	check(file(files, project).includes("lastKnownFileType = file.storyboard; path = \"Game-Splash.storyboard\"") && file(files, project).includes("path = \"Game-Assets.xcassets\""), "Xcode compiles the launch storyboard and its picture");
	check(!file(files, project).includes("UILaunchScreen_Generation") && file(files, "Game-Info.plist").includes("<key>UILaunchStoryboardName</key>\n\t<string>Game-Splash</string>"), "the storyboard replaces the generated launch screen");
	check(file(files, project).split("\"CODE_SIGNING_ALLOWED[sdk=iphonesimulator*]\" = YES;").length == 3, "a simulator shows the storyboard of a signed app only");
	check(file(files, manifest).includes("android:theme=\"@style/SplashTheme\""), "the Android application opens in the splash theme");
	const plain = rendered(mobile);
	check(file(plain, project).includes("UILaunchScreen_Generation = YES") && !file(plain, project).includes("storyboard") && !file(plain, project).includes("iphonesimulator*") && file(plain, manifest).includes("android:theme=\"@android:style/Theme.Material.Light.NoActionBar\""), "a target without a splash opens as before");

	const res = "app/src/main/res/";
	const android = androidSplash(game, 36);
	check(file(android, res + "drawable/splash.xml").includes("android:width=\"144dp\" android:height=\"36.000dp\""), "Android 11 and older draw the picture at its width");
	const icon = file(android, res + "drawable-v31/splash_icon.xml");
	check(icon.includes("android:insetLeft=\"25.000%\" android:insetRight=\"25.000%\"") && icon.includes("android:insetTop=\"43.750%\" android:insetBottom=\"43.750%\""), "Android 12 draws the picture at its width on the 288dp canvas");
	const bare = androidSplash(opened(mobile, "#000", "", 0), 0);
	check(bare.length == 3 && file(bare, res + "values-v31/theme.xml").includes("AnimatedIcon\">@android:color/transparent<") && file(bare, res + "values/theme.xml").includes("@color/splash_background"), "a splash without a picture is the colour alone");

	const storyboard = file(iosSplash(game, 36), "Game-Splash.storyboard");
	check(storyboard.includes("firstAttribute=\"width\" constant=\"144\"") && storyboard.includes("firstAttribute=\"height\" constant=\"36.000\""), "iOS draws the picture at its width");
	const colored = (color: string): string => file(iosSplash(opened(mobile, color, "", 0), 0), "Game-Splash.storyboard");
	check(colored("#F00").includes("red=\"1\" green=\"0\" blue=\"0\" alpha=\"1\"") && colored("#33ff00").includes("red=\"0.2\" green=\"1\" blue=\"0\"") && !colored("#F00").includes("imageView"), "iOS takes both ways to write the colour");

	const refuse = (target: Target, message: string): void => {
		const refused = resolve(describe(target));
		check(!refused.ok && refused.error == message, message + (refused.ok ? "" : " (got: " + refused.error + ")"));
	};
	refuse(opened(mobile, "", "logo.png", 100), "splash of 'Game' needs a backgroundColor");
	refuse(opened(mobile, "", "", 50), "splash of 'Game' needs a backgroundColor");
	refuse(opened(Target.app("Game", "main.ms"), "#000", "", 0), "splash of 'Game' applies to iOS and Android targets only");
	refuse(opened(Target.windowsApp("Game", "main.ms"), "#000", "", 0), "splash of 'Game' applies to iOS and Android targets only");
	refuse(opened(mobile, "#000", "../logo.png", 100), "splash.image of 'Game' must be a relative path inside the source directory: ../logo.png");
	refuse({ ...mobile, splash: { backgroundColor: "#000", image: "logo.png" } }, "splash.image of 'Game' needs a positive imageWidth, got 0");
	refuse(opened(mobile, "#000", "", 100), "splash.imageWidth of 'Game' needs an image");
	check(resolve(describe({ ...mobile, splash: { backgroundColor: "#000" } })).ok, "a colour alone is a splash");
	for (const color of ["black", "#80000000", "#8000", "#GGGGGG"]) {
		refuse(opened(mobile, color, "", 0), "splash.backgroundColor of 'Game' must be #RGB or #RRGGBB, got '" + color + "'");
	}
}
splashScreen();
console.log("android: " + passed.toString() + " assertions passed");
