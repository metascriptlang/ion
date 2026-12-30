export enum Platform { Macos, Ios, Android, Windows }

export function platformName(platform: Platform): string {
	return match (platform) {
		Platform.Macos => "macOS",
		Platform.Ios => "iOS",
		Platform.Android => "Android",
		Platform.Windows => "Windows",
	};
}

export enum Arch { X64, Arm64 }

export function archName(arch: Arch): string {
	return match (arch) {
		Arch.X64 => "x64",
		Arch.Arm64 => "arm64",
	};
}

export enum Slot { Executables, Libraries, Resources }

export function slotName(slot: Slot): string {
	return match (slot) {
		Slot.Executables => "Executables",
		Slot.Libraries => "Libraries",
		Slot.Resources => "Resources",
	};
}

export struct Slice {
	platform: Platform;
	arch: Arch;
	files: Vec<string>;
}

export struct Artifact {
	name: string;
	license: string;
	slices: Vec<Slice>;
}

export struct Placement {
	artifact: Artifact;
	slot: Slot;
	directory: string;
}

// The layers of Android's adaptive icon, as Expo's `android.adaptiveIcon`. Without a `foreground` the
// target's `icon` is drawn into the 72 of 108dp every launcher shows; a `foreground` or a `monochrome`
// (themed icons, Android 13) is a whole 108dp layer.
export struct AdaptiveIcon {
	foreground: string;
	background: string;
	monochrome: string;
}

export const adaptiveIconDefaults: AdaptiveIcon = { foreground: "", background: "#FFFFFF", monochrome: "" };

export struct AndroidSettings {
	minSdk: int32;
	compileSdk: int32;
	targetSdk: int32;
	ndkVersion: string;
	abi: string;
	javaVersion: int32;
	permissions: Vec<string>;
	adaptiveIcon: AdaptiveIcon;
}

const androidDefaults: AndroidSettings = {
	minSdk: 24, compileSdk: 36, targetSdk: 36, ndkVersion: "28.0.13004108", abi: "arm64-v8a", javaVersion: 17, permissions: [], adaptiveIcon: adaptiveIconDefaults,
};

export enum InfoPlistKind { Boolean, String }

export struct InfoPlistEntry {
	key: string;
	kind: InfoPlistKind;
	value: string;
}

export function plistBoolean(key: string, value: boolean): InfoPlistEntry {
	return { key, kind: InfoPlistKind.Boolean, value: value ? "true" : "false" };
}

export function plistString(key: string, value: string): InfoPlistEntry {
	return { key, kind: InfoPlistKind.String, value };
}

export enum StatusBarStyle { Default, Light, Dark }

// The iOS status bar an app starts with: built into the app as `-d:statusBarLight`, `-d:statusBarDark`,
// `-d:statusBarHidden` for its UI framework, and into Info.plist for the launch screen.
export struct StatusBar {
	style: StatusBarStyle;
	hidden: boolean;
}

const statusBarDefaults: StatusBar = { style: StatusBarStyle.Default, hidden: false };

// The orientations a phone or tablet app turns to, as Godot's `window/handheld/orientation`: `Landscape`
// is its sensor_landscape (both landscapes; Android `sensorLandscape`), `Portrait` its sensor_portrait.
export enum Orientation { Any, Portrait, Landscape }

export enum ScreenEdge { Top, Left, Bottom, Right }

// The system's edge gestures on a phone, as Godot's display/window/ios/suppress_ui_gesture and
// hide_home_indicator and its Android export's screen/immersive_mode. iOS: a swipe from a deferred
// edge first shows the home indicator and a second one leaves (Info.plist VoidDeferredSystemGestureEdges
// and VoidHomeIndicatorAutoHidden, read by Void's root view controller). Android: the system bars are
// hidden and a swipe shows them for a moment (the generated activity applies it).
export struct SystemGestures {
	deferredEdges: Vec<ScreenEdge>;
	homeIndicatorAutoHidden: boolean;
	immersive: boolean;
}

const systemGesturesDefaults: SystemGestures = { deferredEdges: [], homeIndicatorAutoHidden: false, immersive: false };

// What the system shows from the tap on the icon to the app's first frame, named as Expo's splash screen
// plugin names it: `image`, a PNG drawn `imageWidth` dp or pt wide in the centre of an opaque
// `backgroundColor`, or without an `image` the colour alone. Without a `backgroundColor` the target opens
// on the platform's own.
export struct Splash {
	backgroundColor: string;
	image: string;
	imageWidth: int32;
}

const splashDefaults: Splash = { backgroundColor: "", image: "", imageWidth: 0 };

export struct AssetCopy {
	source: string;
	destination: string;
}

// A file or directory the app ships: a path keeps its place in the bundle, an AssetCopy names another,
// as Tauri's `bundle.resources` takes a list or a map of source to target.
export type Asset = string | AssetCopy;

export function assetCopy(asset: Readonly<Asset>): AssetCopy {
	return typeof asset == "string" ? { source: asset, destination: asset } : { source: asset.source, destination: asset.destination };
}

export function toJSON(this asset: Readonly<Asset>): AssetCopy {
	return assetCopy(asset);
}

// `destinations` are the platforms one target is generated for, as Tuist's `destinations`: they share
// its name, bundle identity, entry and assets. A field one platform alone has (`developmentTeam`,
// `deploymentTarget`, `infoPlist` on Apple's, `android` on Android) is read by that platform only.
export struct Target {
	name: string;
	displayName: string;
	destinations: Vec<Platform>;
	arch: Arch;
	deploymentTarget: string;
	entry: string;
	bundleId: string;
	dependencies: Vec<string>;
	// The iOS and Android app icon: a 1024x1024 PNG with no alpha channel, or "" for none. The platforms make every other size.
	icon: string;
	splash: Splash;
	assets: Vec<Asset>;
	files: Vec<Placement>;
	developmentTeam: string;
	infoPlist: Vec<InfoPlistEntry>;
	swiftSources: Vec<string>;
	// Passed to every msc build of the target as `-d:<define>`, as std/build's `defines`: `name` or `name=value`.
	defines: Vec<string>;
	urlSchemes: Vec<string>;
	statusBar: StatusBar;
	orientation: Orientation;
	systemGestures: SystemGestures;
	android: AndroidSettings;
}

export struct BundleId {
	target: string;
	value: string;
}

export struct FileContribution {
	target: string;
	placement: Placement;
}

export struct Plugin {
	name: string;
	contribute: (targets: Span<Target>) => Vec<BundleId>;
	files: (targets: Span<Target>) => Vec<FileContribution>;
}

export struct Project {
	name: string;
	targets: Vec<Target>;
	plugins: Vec<Plugin>;
}

export struct BundleIdentity {
	owner: string;
	target: string;
	value: string;
}

export struct PlacedFile {
	owner: string;
	target: string;
	platform: Platform;
	slot: Slot;
	source: string;
	destination: string;
}

export struct Graph {
	name: string;
	targets: Vec<Target>;
	identities: Vec<BundleIdentity>;
	files: Vec<PlacedFile>;
}

function application(name: string, entry: string, destinations: Vec<Platform>, arch: Arch, deploymentTarget: string): Target {
	return {
		name, displayName: "", entry, destinations, arch, deploymentTarget,
		bundleId: "", dependencies: [], icon: "", splash: splashDefaults, assets: [], files: [], developmentTeam: "", infoPlist: [], swiftSources: [], defines: [], urlSchemes: [], statusBar: statusBarDefaults, orientation: Orientation.Any, systemGestures: systemGesturesDefaults, android: androidDefaults,
	};
}

export function app(this typeof Target, name: string, entry: string): Target {
	return application(name, entry, [Platform.Macos], Arch.Arm64, "13.0");
}

export function iosApp(this typeof Target, name: string, entry: string): Target {
	return application(name, entry, [Platform.Ios], Arch.Arm64, "15.0");
}

export function androidApp(this typeof Target, name: string, entry: string): Target {
	return application(name, entry, [Platform.Android], Arch.Arm64, "");
}

export function mobileApp(this typeof Target, name: string, entry: string): Target {
	return application(name, entry, [Platform.Ios, Platform.Android], Arch.Arm64, "15.0");
}

export function windowsApp(this typeof Target, name: string, entry: string): Target {
	return application(name, entry, [Platform.Windows], Arch.X64, "");
}

export function shownName(this target: Target): string {
	return target.displayName == "" ? target.name : target.displayName;
}

// The platform of a target in a resolved graph, where each target has one destination.
export function platform(this target: Target): Platform {
	if (target.destinations.length != 1) throw new Error("target '" + target.name + "' has " + target.destinations.length.toString() + " destinations");
	return target.destinations[0];
}
