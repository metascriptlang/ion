import { Graph, Target, PlacedFile, Platform, Slot, slotName, platformName, InfoPlistKind, InfoPlistEntry, plistBoolean, plistString, StatusBar, StatusBarStyle, Orientation, ScreenEdge } from "./description";
import { GeneratedFile, CopiedFile } from "./gradle";
import { join, basename } from "std/fs/path";
import { isDir } from "std/fs";

export function shellQuote(value: string): string {
	return "'" + value.replaceAll("'", "'\"'\"'") + "'";
}

function quote(value: string): string {
	return "\"" + value.replaceAll("\\", "\\\\").replaceAll("\"", "\\\"").replaceAll("\n", "\\n").replaceAll("\r", "\\r") + "\"";
}

function id(value: int32): string {
	return value.toString().padStart(24, "0");
}

function buildSettings(target: Target): string {
	const platform = match (target.platform()) {
		Platform.Macos => "SDKROOT = macosx; SUPPORTED_PLATFORMS = macosx; " +
			"MACOSX_DEPLOYMENT_TARGET = " + quote(target.deploymentTarget) + "; ",
		Platform.Ios => "SDKROOT = iphoneos; SUPPORTED_PLATFORMS = \"iphoneos iphonesimulator\"; " +
			"IPHONEOS_DEPLOYMENT_TARGET = " + quote(target.deploymentTarget) + "; " +
			"TARGETED_DEVICE_FAMILY = \"1,2\"; " +
			(target.splash.backgroundColor == "" ? "INFOPLIST_KEY_UILaunchScreen_Generation = YES; " : "") +
			"INFOPLIST_KEY_UIApplicationSupportsIndirectInputEvents = YES; " +
			orientations(target.orientation) +
			(target.icon != "" ? "ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon; " : "") +
			"CURRENT_PROJECT_VERSION = 1; MARKETING_VERSION = 1.0; " + launchStatusBar(target.statusBar),
		Platform.Android => "",
		Platform.Windows => "",
	};
	const signing = target.developmentTeam == "" ? "CODE_SIGNING_ALLOWED = NO; " + signedOnSimulator(target) :
		"CODE_SIGN_STYLE = Automatic; DEVELOPMENT_TEAM = " + quote(target.developmentTeam) + "; ";
	const infoPlist = !needsInfoPlistFile(target) ? "" : "INFOPLIST_FILE = " + quote(infoPlistFile(target)) + "; ";
	return platform + signing + infoPlist + "ENABLE_USER_SCRIPT_SANDBOXING = NO; " +
		"GENERATE_INFOPLIST_FILE = YES; PRODUCT_NAME = " + quote(target.name) + "; " +
		"PRODUCT_BUNDLE_IDENTIFIER = " + quote(target.bundleId) + "; " +
		"INFOPLIST_KEY_CFBundleDisplayName = " + quote(target.shownName()) + ";";
}

// SpringBoard draws a launch storyboard only from a signed app and shows black for an unsigned one.
function signedOnSimulator(target: Target): string {
	if (target.splash.backgroundColor == "") return "";
	return "\"CODE_SIGNING_ALLOWED[sdk=iphonesimulator*]\" = YES; \"CODE_SIGN_IDENTITY[sdk=iphonesimulator*]\" = \"-\"; ";
}

// iPad multitasking requires all four orientations, so an app that narrows them runs full screen there.
function orientations(orientation: Orientation): string {
	const all = "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight";
	const landscape = "UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight";
	const lists = match (orientation) {
		Orientation.Any => [all, all],
		Orientation.Portrait => ["UIInterfaceOrientationPortrait", "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown"],
		Orientation.Landscape => [landscape, landscape],
	};
	return "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone = " + quote(lists[0]) + "; " +
		"INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad = " + quote(lists[1]) + "; " +
		(orientation == Orientation.Any ? "" : "INFOPLIST_KEY_UIRequiresFullScreen = YES; ");
}

function launchStatusBar(statusBar: StatusBar): string {
	const style = match (statusBar.style) {
		StatusBarStyle.Default => "",
		StatusBarStyle.Light => "INFOPLIST_KEY_UIStatusBarStyle = UIStatusBarStyleLightContent; ",
		StatusBarStyle.Dark => "INFOPLIST_KEY_UIStatusBarStyle = UIStatusBarStyleDarkContent; ",
	};
	return style + (statusBar.hidden ? "INFOPLIST_KEY_UIStatusBarHidden = YES; " : "");
}

function statusBarDefines(statusBar: StatusBar): string {
	const style = match (statusBar.style) {
		StatusBarStyle.Default => "",
		StatusBarStyle.Light => " -d:statusBarLight",
		StatusBarStyle.Dark => " -d:statusBarDark",
	};
	return style + (statusBar.hidden ? " -d:statusBarHidden" : "");
}

function infoPlistFile(target: Target): string {
	return target.name + "-Info.plist";
}

function xmlText(value: string): string {
	return value.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;");
}

// ProMotion iPhones cap a display link at 60 Hz without this key (Apple's CADisplayLink documentation).
const iosDefaultPlist: InfoPlistEntry = plistBoolean("CADisableMinimumFrameDurationOnPhone", true);

function plistEntries(target: Target): Vec<InfoPlistEntry> {
	let entries: Vec<InfoPlistEntry> = [...target.infoPlist];
	if (target.platform() == Platform.Ios && !target.infoPlist.some((e) => e.key == iosDefaultPlist.key)) entries.push(iosDefaultPlist);
	if (target.systemGestures.homeIndicatorAutoHidden) entries.push(plistBoolean("VoidHomeIndicatorAutoHidden", true));
	if (target.platform() == Platform.Ios && target.splash.backgroundColor != "") entries.push(plistString("UILaunchStoryboardName", splashStoryboard(target)));
	return entries;
}

function edgeName(edge: ScreenEdge): string {
	return match (edge) {
		ScreenEdge.Top => "top",
		ScreenEdge.Left => "left",
		ScreenEdge.Bottom => "bottom",
		ScreenEdge.Right => "right",
	};
}

function needsInfoPlistFile(target: Target): boolean {
	return plistEntries(target).length > 0 || target.urlSchemes.length > 0 || target.systemGestures.deferredEdges.length > 0;
}

// Xcode merges INFOPLIST_FILE with the keys GENERATE_INFOPLIST_FILE writes; INFOPLIST_KEY_* covers a fixed set only.
export function infoPlists(graph: Graph): Result<Vec<GeneratedFile>, string> {
	let files: Vec<GeneratedFile> = [];
	for (const target of graph.targets) {
		const entries = plistEntries(target);
		if (!needsInfoPlistFile(target)) continue;
		let body = "";
		let keys: Vec<string> = [];
		if (target.urlSchemes.length > 0) {
			keys.push("CFBundleURLTypes");
			let schemes = "";
			for (const scheme of target.urlSchemes) schemes += "\t\t\t\t<string>" + scheme + "</string>\n";
			body += "\t<key>CFBundleURLTypes</key>\n\t<array>\n\t\t<dict>\n" +
				"\t\t\t<key>CFBundleURLName</key>\n\t\t\t<string>" + xmlText(target.bundleId) + "</string>\n" +
				"\t\t\t<key>CFBundleURLSchemes</key>\n\t\t\t<array>\n" + schemes + "\t\t\t</array>\n" +
				"\t\t</dict>\n\t</array>\n";
		}
		if (target.systemGestures.deferredEdges.length > 0) {
			keys.push("VoidDeferredSystemGestureEdges");
			let edges = "";
			for (const edge of target.systemGestures.deferredEdges) edges += "\t\t<string>" + edgeName(edge) + "</string>\n";
			body += "\t<key>VoidDeferredSystemGestureEdges</key>\n\t<array>\n" + edges + "\t</array>\n";
		}
		for (const entry of entries) {
			if (entry.key == "CFBundleDisplayName") {
				return Result.err("target '" + target.name + "' sets Info.plist key 'CFBundleDisplayName', which Xcode takes from its build setting: use displayName");
			}
			if (entry.key == "" || keys.includes(entry.key)) {
				return Result.err("target '" + target.name + "' sets Info.plist key '" + entry.key + "' " + (entry.key == "" ? "with no name" : "twice"));
			}
			keys.push(entry.key);
			const value = entry.kind == InfoPlistKind.Boolean ? "<" + entry.value + "/>" : "<string>" + xmlText(entry.value) + "</string>";
			body += "\t<key>" + xmlText(entry.key) + "</key>\n\t" + value + "\n";
		}
		files.push({
			path: infoPlistFile(target),
			content: "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" +
				"<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n" +
				"<plist version=\"1.0\">\n<dict>\n" + body + "</dict>\n</plist>\n",
		});
	}
	return Result.ok(files);
}

export function splashStoryboard(target: Target): string {
	return target.name + "-Splash";
}

export function assetCatalog(target: Target): string {
	return target.name + "-Assets.xcassets";
}

export const catalogInfo = "\"info\": { \"author\": \"xcode\", \"version\": 1 }";

export function iosIconImage(target: Target): CopiedFile {
	return { path: assetCatalog(target) + "/AppIcon.appiconset/AppIcon.png", source: target.icon };
}

export function assetCatalogs(graph: Graph): Vec<GeneratedFile> {
	let files: Vec<GeneratedFile> = [];
	for (const target of graph.targets) {
		if (target.icon == "" && target.splash.image == "") continue;
		files.push({ path: assetCatalog(target) + "/Contents.json", content: "{ " + catalogInfo + " }\n" });
		if (target.icon == "") continue;
		files.push({
			path: assetCatalog(target) + "/AppIcon.appiconset/Contents.json",
			content: "{ \"images\": [{ \"filename\": \"AppIcon.png\", \"idiom\": \"universal\", \"platform\": \"ios\", \"size\": \"1024x1024\" }], " + catalogInfo + " }\n",
		});
	}
	return files;
}

function resourcesPhase(target: Target, base: int32): CopyPhases {
	let result: CopyPhases = { objects: "", phases: "", references: "" };
	let members = "";
	const add = (first: int32, fileType: string, path: string): void => {
		result.objects += `${id(first)} = { isa = PBXFileReference; lastKnownFileType = ${fileType}; path = ${quote(path)}; sourceTree = "<group>"; };\n` +
			`${id(first + 1)} = { isa = PBXBuildFile; fileRef = ${id(first)}; };\n`;
		result.references += id(first) + ",";
		members += id(first + 1) + ",";
	};
	if (target.icon != "" || target.splash.image != "") add(base + 10, "folder.assetcatalog", assetCatalog(target));
	if (target.splash.backgroundColor != "") add(base + 13, "file.storyboard", splashStoryboard(target) + ".storyboard");
	if (members == "") return result;
	result.objects += `${id(base + 12)} = { isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = (${members}); runOnlyForDeploymentPostprocessing = 0; };\n`;
	result.phases = id(base + 12) + ",";
	return result;
}

export const iosEntryFile = "IonMain.m";

export function iosEntry(): string {
	return "#import <Foundation/Foundation.h>\n\n" +
		"extern void MsMain(void);\nextern int cmdCount;\nextern char **cmdLine;\nextern char **gEnv;\nextern int msProgramResult;\n\n" +
		"int main(int argc, char **argv, char **env) {\n" +
		"\tcmdCount = argc;\n\tcmdLine = argv;\n\tgEnv = env;\n" +
		"\t@autoreleasepool {\n\t\tMsMain();\n\t}\n" +
		"\treturn msProgramResult;\n}\n";
}

function defineFlags(target: Target): string {
	let flags = "";
	for (const define of target.defines) flags += " " + shellQuote("-d:" + define);
	return flags;
}

function iosScript(entry: string, compiler: string, statusBar: StatusBar, swiftLibrary: string, defines: string): string {
	return "set -eu\ncompiler=" + shellQuote(compiler) + "\nentry=" + shellQuote(entry) + "\n" +
		"output=\"$TARGET_BUILD_DIR/$EXECUTABLE_PATH\"\n" +
		"trap 'status=$?; if [ \"$status\" -ne 0 ]; then rm -f \"$output\"; fi' 0\n" +
		"case \"$PLATFORM_NAME\" in\n" +
		"  iphonesimulator) suffix=-simulator ;;\n" +
		"  iphoneos) suffix= ;;\n" +
		"  *) echo \"error: unsupported SDK platform: $PLATFORM_NAME\" >&2; exit 1 ;;\n" +
		"esac\n" +
		"case \"$PLATFORM_NAME/$ARCHS\" in\n" +
		"  iphoneos/arm64|iphonesimulator/arm64|iphonesimulator/x86_64) ;;\n" +
		"  *) echo \"error: unsupported architecture set: $ARCHS for $PLATFORM_NAME\" >&2; " +
		"exit 1 ;;\n" +
		"esac\n" +
		"case \"$CONFIGURATION\" in\n" +
		"  Debug) set -- ;;\n" +
		"  Release) set -- --release ;;\n" +
		"  *) echo \"error: unsupported configuration: $CONFIGURATION\" >&2; exit 1 ;;\n" +
		"esac\n" +
		"build=\"$TARGET_TEMP_DIR/msc/$CONFIGURATION/$PLATFORM_NAME/$ARCHS\"\n" +
		"mkdir -p \"$build\" \"$(dirname \"$output\")\"\ncd \"$build\"\n" +
		"\"$(xcrun --find clang)\" -c -fobjc-arc -target $ARCHS-apple-ios$IPHONEOS_DEPLOYMENT_TARGET$suffix " +
		"-isysroot \"$SDKROOT\" \"$PROJECT_DIR/" + iosEntryFile + "\" -o \"$build/IonMain.o\"\n" +
		"\"$compiler\" build \"$entry\" --target=c --os=ios --cpu=\"$ARCHS\" \"--link=$build/IonMain.o\" " +
		"--cc=\"$(xcrun --find clang)\" " +
		"\"--passC=-target $ARCHS-apple-ios$IPHONEOS_DEPLOYMENT_TARGET$suffix " +
		"-isysroot \\\"$SDKROOT\\\"\"" + statusBarDefines(statusBar) + defines +
		(swiftLibrary == "" ? "" : " \"--link=$BUILT_PRODUCTS_DIR/lib" + swiftLibrary + ".a\"" +
			" \"--passL=-L\\\"$SDKROOT/usr/lib/swift\\\" -L\\\"$DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/$PLATFORM_NAME\\\"\"") +
		" \"--output=$output\" \"$@\"\n";
}

function copySubfolder(slot: Slot): int32 {
	return match (slot) {
		Slot.Executables => 6,
		Slot.Libraries => 10,
		Slot.Resources => 7,
	};
}

function destinationDirectory(destination: string): string {
	const slash = destination.lastIndexOf("/");
	return slash < 0 ? "" : destination.slice(0, slash);
}

// An Xcode copy phase keeps the source's name.
function renamed(placed: PlacedFile): boolean {
	return placed.slot == Slot.Resources && basename(placed.source) != basename(placed.destination);
}

function renamingCopy(placed: PlacedFile, root: string): string {
	return "set -eu\nto=\"$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH\"/" + shellQuote(placed.destination) +
		"\nrm -rf \"$to\"\nditto " + shellQuote(join(root, placed.source)) + " \"$to\"\n";
}

struct CopyPhases {
	objects: string;
	phases: string;
	references: string;
}

function copyPhases(graph: Graph, target: Target, root: string, index: int32): CopyPhases {
	let result: CopyPhases = { objects: "", phases: "", references: "" };
	let groups: Vec<string> = [];
	let ordinal: int32 = 0;
	for (const placed of graph.files) {
		if (placed.target != target.name) continue;
		if (renamed(placed)) {
			const phaseId = id(800000 + index * 1000 + ordinal);
			ordinal += 1;
			result.phases += phaseId + ",";
			result.objects += `${phaseId} = { isa = PBXShellScriptBuildPhase; buildActionMask = 2147483647; files = (); inputPaths = (); outputPaths = (); alwaysOutOfDate = 1; name = ${quote("Copy " + placed.destination)}; runOnlyForDeploymentPostprocessing = 0; shellPath = /bin/sh; shellScript = ${quote(renamingCopy(placed, root))}; };\n`;
			continue;
		}
		const key = slotName(placed.slot) + "|" + destinationDirectory(placed.destination);
		if (groups.includes(key)) continue;
		let members = "";
		for (const member of graph.files) {
			if (member.target != target.name || renamed(member)) continue;
			if (slotName(member.slot) + "|" + destinationDirectory(member.destination) != key) continue;
			const buildFileId = id(300000 + index * 1000 + ordinal);
			const referenceId = id(400000 + index * 1000 + ordinal);
			members += buildFileId + ",";
			result.references += referenceId + ",";
			result.objects += `${buildFileId} = { isa = PBXBuildFile; fileRef = ${referenceId}; };\n`;
			const fileType = isDir(join(root, member.source)) ? "folder" : "file";
			result.objects += `${referenceId} = { isa = PBXFileReference; lastKnownFileType = ${fileType}; path = ${quote(join(root, member.source))}; sourceTree = "<absolute>"; };\n`;
			ordinal += 1;
		}
		const phaseId = id(500000 + index * 1000 + groups.length);
		result.phases += phaseId + ",";
		result.objects += `${phaseId} = { isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = ${quote(destinationDirectory(placed.destination))}; dstSubfolderSpec = ${copySubfolder(placed.slot)}; files = (${members}); runOnlyForDeploymentPostprocessing = 0; };\n`;
		groups.push(key);
	}
	return result;
}

// A target's Swift sources become a static library Xcode compiles first; the Compile MetaScript
// phase links it into the executable msc owns, as it links IonMain.o.
function swiftLibraryTarget(target: Target, root: string, index: int32, base: int32): CopyPhases {
	const name = target.name + "Swift";
	let result: CopyPhases = { objects: "", phases: "", references: "" };
	let files = "";
	for (let k: int32 = 0; k < target.swiftSources.length; k += 1) {
		const buildFileId = id(600000 + index * 1000 + k);
		const referenceId = id(700000 + index * 1000 + k);
		files += buildFileId + ",";
		result.references += referenceId + ",";
		result.objects += `${buildFileId} = { isa = PBXBuildFile; fileRef = ${referenceId}; };\n`;
		result.objects += `${referenceId} = { isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = ${quote(join(root, target.swiftSources[k]))}; sourceTree = "<absolute>"; };\n`;
	}
	const settings = "SDKROOT = iphoneos; SUPPORTED_PLATFORMS = \"iphoneos iphonesimulator\"; " +
		"IPHONEOS_DEPLOYMENT_TARGET = " + quote(target.deploymentTarget) + "; TARGETED_DEVICE_FAMILY = \"1,2\"; " +
		"PRODUCT_NAME = " + quote(name) + "; SWIFT_VERSION = 5.0; SKIP_INSTALL = YES; CODE_SIGNING_ALLOWED = NO; ENABLE_USER_SCRIPT_SANDBOXING = NO; ";
	// Removed before Swift compiles, so a failed Swift build leaves no stale runnable app behind.
	const stale = "rm -f \"$BUILT_PRODUCTS_DIR/" + target.name + ".app/" + target.name + "\"\n";
	result.objects += `${id(base + 58)} = { isa = PBXShellScriptBuildPhase; buildActionMask = 2147483647; files = (); inputPaths = (); outputPaths = (); alwaysOutOfDate = 1; name = "Remove Stale Executable"; runOnlyForDeploymentPostprocessing = 0; shellPath = /bin/sh; shellScript = ${quote(stale)}; };\n`;
	result.objects += `${id(base + 50)} = { isa = PBXNativeTarget; name = ${quote(name)}; productName = ${quote(name)}; productType = "com.apple.product-type.library.static"; productReference = ${id(base + 51)}; buildConfigurationList = ${id(base + 52)}; buildPhases = (${id(base + 58)},${id(base + 55)},); buildRules = (); dependencies = (); };\n`;
	result.objects += `${id(base + 51)} = { isa = PBXFileReference; explicitFileType = archive.ar; path = ${quote("lib" + name + ".a")}; sourceTree = BUILT_PRODUCTS_DIR; };\n`;
	result.objects += `${id(base + 52)} = { isa = XCConfigurationList; buildConfigurations = (${id(base + 53)},${id(base + 54)},); defaultConfigurationIsVisible = 0; defaultConfigurationName = Debug; };\n`;
	result.objects += `${id(base + 53)} = { isa = XCBuildConfiguration; name = Debug; buildSettings = { ${settings}}; };\n`;
	result.objects += `${id(base + 54)} = { isa = XCBuildConfiguration; name = Release; buildSettings = { ${settings}}; };\n`;
	result.objects += `${id(base + 55)} = { isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (${files}); runOnlyForDeploymentPostprocessing = 0; };\n`;
	result.objects += `${id(base + 56)} = { isa = PBXContainerItemProxy; containerPortal = ${id(1)}; proxyType = 1; remoteGlobalIDString = ${id(base + 50)}; remoteInfo = ${quote(name)}; };\n`;
	result.objects += `${id(base + 57)} = { isa = PBXTargetDependency; target = ${id(base + 50)}; targetProxy = ${id(base + 56)}; };\n`;
	return result;
}

export function xcodeProject(graph: Graph, root: string, compiler: string): Result<string, string> {
	for (const target of graph.targets) {
		if (target.platform() == Platform.Android || target.platform() == Platform.Windows) {
			return Result.err("Xcode project cannot contain the " + platformName(target.platform()) + " target '" + target.name + "'");
		}
		if (target.platform() != graph.targets[0].platform()) {
			return Result.err(
				"Xcode project cannot mix macOS and iOS targets: " +
				graph.targets[0].name + " and " + target.name,
			);
		}
	}
	let objects = "";
	let targets = "";
	let products = "";
	let sources = "";
	for (let i: int32 = 0; i < graph.targets.length; i += 1) {
		const target = graph.targets[i];
		const base: int32 = 100 + i * 100;
		const targetId = id(base);
		targets += targetId + ",";
		products += id(base + 1) + ",";
		sources += id(base + 6) + ",";
		let dependencies = "";
		for (let di: int32 = 0; di < target.dependencies.length; di += 1) {
			for (let ti: int32 = 0; ti < graph.targets.length; ti += 1) {
				if (graph.targets[ti].name != target.dependencies[di]) continue;
				const dependencyId = id(100000 + i * 1000 + di);
				const proxyId = id(200000 + i * 1000 + di);
				dependencies += dependencyId + ",";
				objects += `${proxyId} = { isa = PBXContainerItemProxy; containerPortal = ${id(1)}; proxyType = 1; remoteGlobalIDString = ${id(100 + ti * 100)}; remoteInfo = ${quote(graph.targets[ti].name)}; };\n`;
				objects += `${dependencyId} = { isa = PBXTargetDependency; target = ${id(100 + ti * 100)}; targetProxy = ${proxyId}; };\n`;
			}
		}
		if (target.swiftSources.length > 0) {
			const library = swiftLibraryTarget(target, root, i, base);
			objects += library.objects;
			targets += id(base + 50) + ",";
			products += id(base + 51) + ",";
			sources += library.references;
			dependencies += id(base + 57) + ",";
		}
		const copies = copyPhases(graph, target, root, i);
		objects += copies.objects;
		sources += copies.references;
		const compiled = resourcesPhase(target, base);
		objects += compiled.objects;
		sources += compiled.references;
		const entry = root + "/" + target.entry;
		const script = target.platform() == Platform.Ios ? iosScript(entry, compiler, target.statusBar, target.swiftSources.length == 0 ? "" : target.name + "Swift", defineFlags(target)) :
			"set -eu\ncd " + shellQuote(root) +
			"\nmkdir -p \"$TARGET_BUILD_DIR/" + target.name + ".app/Contents/MacOS\"\n" +
			shellQuote(compiler) + " build " + shellQuote(target.entry) +
			" --target=c --cc=clang" + defineFlags(target) + " --output=\"$TARGET_BUILD_DIR/$EXECUTABLE_PATH\"\n";
		objects += `${targetId} = { isa = PBXNativeTarget; name = ${quote(target.name)}; productName = ${quote(target.name)}; productType = "com.apple.product-type.application"; productReference = ${id(base + 1)}; buildConfigurationList = ${id(base + 2)}; buildPhases = (${id(base + 5)},${compiled.phases}${copies.phases}); buildRules = (); dependencies = (${dependencies}); };\n`;
		objects += `${id(base + 1)} = { isa = PBXFileReference; explicitFileType = wrapper.application; path = ${quote(target.name + ".app")}; sourceTree = BUILT_PRODUCTS_DIR; };\n`;
		objects += `${id(base + 2)} = { isa = XCConfigurationList; buildConfigurations = (${id(base + 3)},${id(base + 4)},); defaultConfigurationIsVisible = 0; defaultConfigurationName = Debug; };\n`;
		objects += `${id(base + 3)} = { isa = XCBuildConfiguration; name = Debug; buildSettings = { ${buildSettings(target)} }; };\n`;
		objects += `${id(base + 4)} = { isa = XCBuildConfiguration; name = Release; buildSettings = { ${buildSettings(target)} }; };\n`;
		objects += `${id(base + 5)} = { isa = PBXShellScriptBuildPhase; buildActionMask = 2147483647; files = (); inputPaths = (); outputPaths = ("$(TARGET_BUILD_DIR)/$(EXECUTABLE_PATH)",); alwaysOutOfDate = 1; name = "Compile MetaScript"; runOnlyForDeploymentPostprocessing = 0; shellPath = /bin/sh; shellScript = ${quote(script)}; };\n`;
		objects += `${id(base + 6)} = { isa = PBXFileReference; lastKnownFileType = text; path = ${quote(root + "/" + target.entry)}; sourceTree = "<absolute>"; };\n`;
	}
	objects += `${id(1)} = { isa = PBXProject; attributes = { LastUpgradeCheck = 1600; }; buildConfigurationList = ${id(4)}; compatibilityVersion = "Xcode 14.0"; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en,Base,); mainGroup = ${id(2)}; productRefGroup = ${id(3)}; projectDirPath = ""; projectRoot = ""; targets = (${targets}); };\n`;
	objects += `${id(2)} = { isa = PBXGroup; children = (${sources}${id(3)},); sourceTree = "<group>"; };\n`;
	objects += `${id(3)} = { isa = PBXGroup; children = (${products}); name = Products; sourceTree = "<group>"; };\n`;
	objects += `${id(4)} = { isa = XCConfigurationList; buildConfigurations = (${id(5)},${id(6)},); defaultConfigurationIsVisible = 0; defaultConfigurationName = Debug; };\n`;
	objects += `${id(5)} = { isa = XCBuildConfiguration; name = Debug; buildSettings = { ALWAYS_SEARCH_USER_PATHS = NO; }; };\n`;
	objects += `${id(6)} = { isa = XCBuildConfiguration; name = Release; buildSettings = { ALWAYS_SEARCH_USER_PATHS = NO; }; };\n`;
	return Result.ok(`{ archiveVersion = 1; classes = {}; objectVersion = 56; objects = {\n${objects}}; rootObject = ${id(1)}; }\n`);
}
