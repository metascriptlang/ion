import { readResource } from "../../src/window";
import { appDataDir } from "../../src/paths";
import { ensureDir, readFile, writeFile } from "std/fs";
import { join } from "std/fs/path";

@include("./fixture.h");
@compile("./host.m", "-fobjc-arc");
@passL("-framework UIKit");
@passL("-framework Foundation");

extern function ionFixtureRun(value: int32): void;
extern function ionFixtureAsset(found: int32): void;

function keeps(): boolean {
	const dir = appDataDir();
	if (!dir.ok || !dir.value.endsWith("/Library/Application Support/dev.ion.IonIos")) return false;
	ensureDir(dir.value);
	const file = join(dir.value, "ion-kept.txt");
	const written = writeFile(file, "kept");
	const read = readFile(file);
	return written.ok && read.ok && read.value == "kept";
}

const asset = readResource("assets/marker.txt");
const nested = readResource("bundle/nested/inner.txt");
const found = asset.ok && asset.value.asString() == "ion asset\n" && nested.ok && nested.value.asString() == "nested asset\n" && keeps();
ionFixtureAsset(found ? 1 as int32 : 0 as int32);
ionFixtureRun(0);
