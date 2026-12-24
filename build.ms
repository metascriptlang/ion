import {
	Arg,
	BuildNode,
	LazyPath,
	executable,
	glob,
	mscExe,
	option,
	path,
	project,
	step,
	systemCommand,
	test,
} from "std/build";
import { isDir } from "std/fs";
import { dirname } from "std/fs/path";

project({
	entry: "./src/index.ms",
	fmt: {
		useTabs: true,
	},
	package: {
		name: "@metascript/ion",
		version: "0.0.1",
		description:
			"Native desktop shell for MetaScript — system webview, no Chromium bundled",
		license: "MIT",
		bin: {
			ion: "cli/main.ms",
		},
		files: [
			"cli/**/*.ms",
			"tooling/generator/*.ms",
			"tooling/generator/android/**",
			"src/**/*.ms",
			"src/**/*.c",
			"src/**/*.h",
			"src/**/*.m",
			"src/**/*.cpp",
			"src/**/*.hpp",
			"src/platform/android/audio/**",
			"src/platform/android/gamepad/**",
			"vendor/**",
			"scripts/**",
			"assets/**",
		],
	},
});

const chosenTests = option(
	"tests",
	"only these test files, one -Dtests= each (the gate runs every check and test file by default)",
	[] as string[],
);

const msc = path(mscExe());
const mscDir = dirname(mscExe());
const mscHome = [mscDir, dirname(mscDir)].find((home: string): boolean => isDir(`${home}/std`));
if (mscHome === undefined) throw new Error(`no std beside ${mscExe()} or one level above it`);
const std = path(`${mscHome}/std`);

function check(
	args: Arg[],
	inputs: LazyPath[],
	description: string,
): BuildNode {
	const argv: Arg[] = [msc, "check"];
	return systemCommand(argv.concat(args), {
		inputs: [...inputs, std],
		expectExitCode: 0,
		description,
	});
}

export const library = check(
	[path("src/index.ms")],
	[path("src")],
	"check src/index.ms",
);
export const cli = check(
	[path("cli/main.ms")],
	[path("cli"), path("src"), path("tooling/generator")],
	"check cli/main.ms",
);
export const generator = check(
	["--target=raiser", path("tooling/generator/generate.ms")],
	[path("tooling/generator")],
	"check --target=raiser tooling/generator/generate.ms",
);
export const example = executable({ entry: path("examples/helloWebview.ms") });

const testFiles = [
	...glob("test/*.ms"),
	...glob("test/common/*.ms"),
	...glob("src/cli/test/*.ms"),
].filter(
	(entry: LazyPath): boolean =>
		chosenTests.length == 0 ||
		chosenTests.some((t: string): boolean => entry.sub.endsWith(t)),
);
const unknown = chosenTests.filter(
	(t: string): boolean =>
		!testFiles.some((entry: LazyPath): boolean => entry.sub.endsWith(t)),
);
if (unknown.length > 0) throw new Error(
	`-Dtests names no test file under test/, test/common/ or src/cli/test/: ${unknown.join(", ")}`,
);

export const tests = step({
	description: "every test file of Ion",
	inputs: testFiles.map((entry: LazyPath): BuildNode => {
		const t = test({ entry });
		t.describe(`test ${entry.sub}`);
		return t;
	}),
});

export const gate =
	chosenTests.length > 0
		? tests
		: step({
				description: "Ion's gate",
				inputs: [library, cli, generator, example, tests],
			});
