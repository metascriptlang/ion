import {
	Project,
	StatusBarStyle, Orientation,
	Graph,
	Target,
	BundleIdentity,
	Platform,
	Placement,
	PlacedFile,
	Slot,
	platformName,
	archName,
	slotName,
	assetCopy,
	adaptiveIconDefaults,
} from "./description";
import { basename } from "std/fs/path";

function targetIndex(targets: Span<Target>, name: string): int32 {
	for (let i = 0; i < targets.length; i += 1) {
		if (targets[i].name == name) return i;
	}
	return -1;
}

function validName(value: string): boolean {
	if (value == "") return false;
	for (let i = 0; i < value.byteLength; i += 1) {
		const c = value.byteAt(i);
		if ((c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 45 || c == 95) continue;
		return false;
	}
	return true;
}

// One line of text; Xcode expands "$(" and "${" in the build setting that carries it.
function validDisplayName(value: string): boolean {
	if (value != value.trim() || value.includes("$(") || value.includes("${")) return false;
	for (let i = 0; i < value.byteLength; i += 1) {
		if (value.byteAt(i) < 32 || value.byteAt(i) == 127) return false;
	}
	return true;
}

// RFC 3986 section 3.1: a letter, then letters, digits, "+", "-" or ".".
function validScheme(value: string): boolean {
	if (value == "") return false;
	for (let i = 0; i < value.byteLength; i += 1) {
		const c = value.byteAt(i);
		const letter = (c >= 65 && c <= 90) || (c >= 97 && c <= 122);
		if (letter || (i > 0 && ((c >= 48 && c <= 57) || c == 43 || c == 45 || c == 46))) continue;
		return false;
	}
	return true;
}

const generatorDefines: readonly string[] = ["ionAndroidLibraries", "statusBarLight", "statusBarDark", "statusBarHidden"];

function defineName(define: string): string {
	const equals = define.indexOf("=");
	return equals < 0 ? define : define.slice(0, equals);
}

function validDefineName(name: string): boolean {
	if (name == "") return false;
	for (let i = 0; i < name.byteLength; i += 1) {
		const c = name.byteAt(i);
		const letter = (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95;
		if (letter || (i > 0 && c >= 48 && c <= 57)) continue;
		return false;
	}
	return true;
}

function validDeploymentTarget(value: string): boolean {
	const parts = value.split(".");
	if (parts.length < 2 || parts.length > 3) return false;
	for (const part of parts) {
		if (part == "") return false;
		for (let i = 0; i < part.byteLength; i += 1) {
			const c = part.byteAt(i);
			if (c < 48 || c > 57) return false;
		}
	}
	return true;
}

function quoted(value: string): string {
	return "'" + value + "'";
}

function validRelativePath(path: string): boolean {
	if (path == "" || path.startsWith("/") || path.startsWith("\\") || path.includes(":")) return false;
	for (const segment of path.replaceAll("\\", "/").split("/")) {
		if (segment == "" || segment == "." || segment == "..") return false;
	}
	return true;
}

function claim(identity: BundleIdentity): string {
	return identity.owner + " sets " + quoted(identity.value);
}

function cyclePath(targets: Span<Target>, ready: Vec<string>): string {
	let current = "";
	for (const target of targets) {
		if (!ready.includes(target.name)) {
			current = target.name;
			break;
		}
	}
	let path: Vec<string> = [];
	while (!path.includes(current)) {
		path.push(current);
		for (const dependency of targets[targetIndex(targets, current)].dependencies) {
			if (!ready.includes(dependency)) {
				current = dependency;
				break;
			}
		}
	}
	let cycle = "";
	let inCycle = false;
	for (const name of path) {
		if (name == current) inCycle = true;
		if (inCycle) cycle += name + " -> ";
	}
	return cycle + current;
}

function record(ref graph: Graph, identity: BundleIdentity): Result<void, string> {
	for (const previous of graph.identities) {
		if (previous.target == identity.target && previous.value != identity.value) {
			return Result.err("bundle identity conflict for " + quoted(identity.target) + ": " + claim(previous) + ", " + claim(identity));
		}
	}
	graph.targets[targetIndex(graph.targets, identity.target)].bundleId = identity.value;
	graph.identities.push(identity);
	return Result.ok(null);
}

function describe(placed: PlacedFile): string {
	return placed.owner + " places " + quoted(placed.source) + " at " + slotName(placed.slot) + " " +
		quoted(placed.destination);
}

function recordFile(ref graph: Graph, placed: PlacedFile): Result<void, string> {
	for (const previous of graph.files) {
		if (previous.target != placed.target || previous.platform != placed.platform || previous.slot != placed.slot) continue;
		if (previous.destination != placed.destination) continue;
		if (previous.source == placed.source) return Result.ok(null);
		return Result.err(
			"file conflict for " + quoted(placed.target) + ": " + describe(previous) + ", " + describe(placed),
		);
	}
	graph.files.push(placed);
	return Result.ok(null);
}

function refuseAndroid(owner: string, name: string, target: Target, platform: Platform): Result<void, string> {
	if (platform != Platform.Android) return Result.ok(null);
	return Result.err(
		"artifact files are not placed for Android targets yet; " + owner + " places " + quoted(name) +
		" into " + quoted(target.name),
	);
}

function placeOn(ref graph: Graph, owner: string, target: Target, platform: Platform, placement: Placement): Result<void, string> {
	const artifact = placement.artifact;
	const by = owner + " into " + quoted(target.name);
	try refuseAndroid(owner, artifact.name, target, platform);
	if (placement.directory != "" && !validRelativePath(placement.directory)) {
		return Result.err(
			"directory " + quoted(placement.directory) + " of " + quoted(artifact.name) +
			" must be a relative path inside the slot, placed by " + by,
		);
	}
	for (const slice of artifact.slices) {
		if (slice.platform != platform || slice.arch != target.arch) continue;
		for (const source of slice.files) {
			const name = basename(source);
			const destination = placement.directory == "" ? name : placement.directory + "/" + name;
			try recordFile(graph, { owner, target: target.name, platform, slot: placement.slot, source, destination });
		}
		return Result.ok(null);
	}
	return Result.err(
		"artifact " + quoted(artifact.name) + " has no slice for " + platformName(platform) + " " +
		archName(target.arch) + ", placed by " + by,
	);
}

function place(ref graph: Graph, owner: string, target: Target, placement: Placement): Result<void, string> {
	for (const platform of target.destinations) try placeOn(graph, owner, target, platform, placement);
	return Result.ok(null);
}

function validColor(value: string): boolean {
	if (!value.startsWith("#") || ![4, 5, 7, 9].includes(value.length)) return false;
	return value.slice(1).split("").every((digit) => "0123456789abcdefABCDEF".includes(digit));
}

function checkIcon(target: Target): Result<void, string> {
	const layers = target.android.adaptiveIcon;
	const ofTarget = " of " + quoted(target.name);
	if (target.icon == "") {
		if (layers.foreground == "" && layers.monochrome == "" && layers.background == adaptiveIconDefaults.background) return Result.ok(null);
		return Result.err("android.adaptiveIcon" + ofTarget + " needs the target's icon");
	}
	if (!target.destinations.includes(Platform.Ios) && !target.destinations.includes(Platform.Android)) {
		return Result.err("icon" + ofTarget + " applies to iOS and Android targets only");
	}
	for (const path of [target.icon, layers.foreground, layers.monochrome]) {
		if (path != "" && !validRelativePath(path)) return Result.err("icon image" + ofTarget + " must be a relative path inside the source directory: " + path);
	}
	if (!validColor(layers.background)) {
		return Result.err("android.adaptiveIcon.background" + ofTarget + " must be #RGB, #ARGB, #RRGGBB or #AARRGGBB, got " + quoted(layers.background));
	}
	return Result.ok(null);
}

function checkSplash(target: Target): Result<void, string> {
	const splash = target.splash;
	const ofTarget = " of " + quoted(target.name);
	if (splash.backgroundColor == "") {
		if (splash.image == "" && splash.imageWidth == 0) return Result.ok(null);
		return Result.err("splash" + ofTarget + " needs a backgroundColor");
	}
	if (!target.destinations.includes(Platform.Ios) && !target.destinations.includes(Platform.Android)) {
		return Result.err("splash" + ofTarget + " applies to iOS and Android targets only");
	}
	if (!validColor(splash.backgroundColor) || ![4, 7].includes(splash.backgroundColor.length)) {
		return Result.err("splash.backgroundColor" + ofTarget + " must be #RGB or #RRGGBB, got " + quoted(splash.backgroundColor));
	}
	if (splash.image != "" && !validRelativePath(splash.image)) {
		return Result.err("splash.image" + ofTarget + " must be a relative path inside the source directory: " + splash.image);
	}
	if (splash.image == "" && splash.imageWidth != 0) return Result.err("splash.imageWidth" + ofTarget + " needs an image");
	if (splash.image != "" && splash.imageWidth <= 0) {
		return Result.err("splash.image" + ofTarget + " needs a positive imageWidth, got " + splash.imageWidth.toString());
	}
	return Result.ok(null);
}

function apple(platform: Platform): boolean {
	return platform == Platform.Macos || platform == Platform.Ios;
}

function splitByDestination(ref graph: Graph): void {
	let split: Vec<Target> = [];
	for (const target of graph.targets) {
		const shared = target.destinations.some(apple);
		for (const platform of target.destinations) {
			const deploymentTarget = shared && !apple(platform) ? "" : target.deploymentTarget;
			split.push({ ...target, destinations: [platform], deploymentTarget });
		}
	}
	graph.targets = split;
}

export function resolve(this project: Project): Result<Graph, string> {
	if (!validName(project.name)) return Result.err("invalid project name: " + quoted(project.name));
	if (project.targets.length == 0) return Result.err("project " + quoted(project.name) + " has no targets");
	let graph: Graph = { name: project.name, targets: project.targets, identities: [], files: [] };
	for (let i = 0; i < graph.targets.length; i += 1) {
		const target = graph.targets[i];
		if (!validName(target.name)) return Result.err("invalid target name: " + quoted(target.name));
		if (!validDisplayName(target.displayName)) return Result.err("invalid displayName of " + quoted(target.name) + ": " + quoted(target.displayName));
		if (target.entry == "") return Result.err("target " + quoted(target.name) + " has no entry");
		const destinations = target.destinations;
		if (destinations.length == 0) return Result.err("target " + quoted(target.name) + " has no destinations");
		for (let di = 0; di < destinations.length; di += 1) {
			if (destinations.indexOf(destinations[di]) != di) {
				return Result.err("target " + quoted(target.name) + " names the destination " + platformName(destinations[di]) + " twice");
			}
		}
		const ios = destinations.includes(Platform.Ios);
		const android = destinations.includes(Platform.Android);
		if (destinations.some(apple) && !validDeploymentTarget(target.deploymentTarget)) {
			return Result.err(
				"invalid deployment target for " + quoted(target.name) + ": " +
				quoted(target.deploymentTarget) + " (expected major.minor or major.minor.patch)",
			);
		}
		if (!ios && (target.statusBar.style != StatusBarStyle.Default || target.statusBar.hidden)) {
			return Result.err("statusBar of " + quoted(target.name) + " applies to iOS targets only");
		}
		if (!ios && !android && target.orientation != Orientation.Any) {
			return Result.err("orientation of " + quoted(target.name) + " applies to iOS and Android targets only");
		}
		try checkIcon(target);
		try checkSplash(target);
		const gestures = target.systemGestures;
		if (!ios && (gestures.deferredEdges.length > 0 || gestures.homeIndicatorAutoHidden)) {
			return Result.err("systemGestures.deferredEdges and homeIndicatorAutoHidden of " + quoted(target.name) + " apply to iOS targets only");
		}
		if (!android && gestures.immersive) {
			return Result.err("systemGestures.immersive of " + quoted(target.name) + " applies to Android targets only");
		}
		for (let i = 0; i < gestures.deferredEdges.length; i++) {
			if (gestures.deferredEdges.indexOf(gestures.deferredEdges[i]) != i) {
				return Result.err("systemGestures.deferredEdges of " + quoted(target.name) + " names an edge twice");
			}
		}
		if (target.swiftSources.length > 0 && !ios) {
			return Result.err("swiftSources of " + quoted(target.name) + " apply to iOS targets only");
		}
		if (target.swiftSources.length > 0 && targetIndex(graph.targets, target.name + "Swift") >= 0) {
			return Result.err("the Swift library of " + quoted(target.name) + " would be named " + quoted(target.name + "Swift") + ", which another target already is");
		}
		for (let di = 0; di < target.defines.length; di += 1) {
			const name = defineName(target.defines[di]);
			if (!validDefineName(name)) return Result.err("invalid define for " + quoted(target.name) + ": " + quoted(target.defines[di]) + " (expected name or name=value)");
			if (generatorDefines.includes(name)) return Result.err("define " + quoted(name) + " of " + quoted(target.name) + " is set by the generator");
			for (let dj = 0; dj < di; dj += 1) {
				if (defineName(target.defines[dj]) == name) return Result.err("define " + quoted(name) + " of " + quoted(target.name) + " is set twice");
			}
		}
		for (const source of target.swiftSources) {
			if (!source.endsWith(".swift")) return Result.err("Swift source of " + quoted(target.name) + " must end in .swift: " + source);
		}
		if (target.urlSchemes.length > 0 && destinations.includes(Platform.Windows)) {
			return Result.err("urlSchemes of " + quoted(target.name) + " apply to macOS, iOS and Android targets only");
		}
		for (let si = 0; si < target.urlSchemes.length; si += 1) {
			const scheme = target.urlSchemes[si];
			if (!validScheme(scheme)) return Result.err("invalid URL scheme for " + quoted(target.name) + ": " + quoted(scheme));
			if (target.urlSchemes.indexOf(scheme) != si) return Result.err("URL scheme " + quoted(scheme) + " of " + quoted(target.name) + " is declared twice");
		}
		if (targetIndex(graph.targets, target.name) != i) return Result.err("the target " + quoted(target.name) + " is declared multiple times");
		for (const dependency of target.dependencies) {
			if (targetIndex(graph.targets, dependency) < 0) {
				return Result.err("couldn't find target " + quoted(dependency) + " required by " + quoted(target.name));
			}
		}
	}
	let ready: Vec<string> = [];
	while (ready.length < graph.targets.length) {
		const before = ready.length;
		for (const target of graph.targets) {
			if (ready.includes(target.name)) continue;
			let satisfied = true;
			for (const dependency of target.dependencies) {
				if (!ready.includes(dependency)) satisfied = false;
			}
			if (satisfied) ready.push(target.name);
		}
		if (before == ready.length) return Result.err("circular dependency between targets: " + cyclePath(graph.targets, ready));
	}
	for (const target of graph.targets) {
		for (const placement of target.files) try place(graph, "manifest", target, placement);
	}
	for (const target of graph.targets) {
		for (const asset of target.assets) {
			const copy = assetCopy(asset);
			if (!validRelativePath(copy.source)) {
				return Result.err("asset of " + quoted(target.name) + " must be a relative path inside the source directory: " + copy.source);
			}
			if (!validRelativePath(copy.destination)) {
				return Result.err("destination of asset " + quoted(copy.source) + " of " + quoted(target.name) + " must be a relative path inside the bundle: " + copy.destination);
			}
			for (const platform of target.destinations) {
				try recordFile(graph, { owner: "manifest", target: target.name, platform, slot: Slot.Resources, source: copy.source, destination: copy.destination });
			}
		}
	}
	for (const target of project.targets) {
		if (target.bundleId != "") try record(graph, { owner: "manifest", target: target.name, value: target.bundleId });
	}
	for (const plugin of project.plugins) {
		const owner = "plugin " + plugin.name;
		let input: Vec<Target> = graph.targets;
		for (const id of plugin.contribute(input)) {
			if (targetIndex(graph.targets, id.target) < 0) return Result.err(owner + " contributes to missing target " + quoted(id.target));
			if (id.value == "") return Result.err(owner + " contributes an empty bundle identity to " + quoted(id.target));
			try record(graph, { owner, target: id.target, value: id.value });
		}
		let filesInput: Vec<Target> = graph.targets;
		for (const contribution of plugin.files(filesInput)) {
			const index = targetIndex(graph.targets, contribution.target);
			if (index < 0) return Result.err(owner + " contributes to missing target " + quoted(contribution.target));
			try place(graph, owner, graph.targets[index], contribution.placement);
		}
	}
	for (const target of graph.targets) {
		if (target.bundleId == "") return Result.err("missing bundle identity for " + quoted(target.name));
	}
	splitByDestination(graph);
	return Result.ok(graph);
}
