import { Graph, Target, Platform } from "./description";
import { CopiedFile, androidIconImages } from "./gradle";
import { iosIconImage } from "./xcode";
import { isFile, readFileBytes } from "std/fs";

const iconSize = 1024;
const pngSignature: Vec<uint8> = [137, 80, 78, 71, 13, 10, 26, 10];
const chunkTRNS = 0x74524E53;
const chunkIDAT = 0x49444154;

export struct Png {
	width: number;
	height: number;
	alpha: boolean;
}

function readPng(path: string): Result<Png, string> {
	const read = readFileBytes(path);
	if (!read.ok) return Result.err("cannot be read: " + read.error.message);
	const bytes = read.value;
	if (bytes.length < 33 || !pngSignature.every((byte, i) => bytes[i] == byte)) return Result.err("is not a PNG");
	const colorType = bytes[25];
	let alpha = colorType == 4 || colorType == 6;
	let at: number = 33;
	while (!alpha && at + 8 <= bytes.length) {
		const chunk = bytes.readUInt32BE(at + 4);
		if (chunk == chunkIDAT) break;
		alpha = chunk == chunkTRNS;
		at += 12 + bytes.readUInt32BE(at);
	}
	return Result.ok({ width: bytes.readUInt32BE(16), height: bytes.readUInt32BE(20), alpha });
}

export function checkPng(field: string, target: Target, source: string, root: string): Result<Png, string> {
	const subject = field + " of '" + target.name + "' ";
	if (!isFile(root + "/" + source)) return Result.err(subject + "does not exist: " + source);
	const png = readPng(root + "/" + source);
	if (!png.ok) return Result.err(subject + png.error + ": " + source);
	return png;
}

function pixels(png: Png): string {
	return png.width.toString() + "x" + png.height.toString();
}

function checkIcon(target: Target, root: string): Result<void, string> {
	const png = try checkPng("icon", target, target.icon, root);
	if (png.width != iconSize || png.height != iconSize) {
		return Result.err("icon of '" + target.name + "' must be 1024x1024, got " + pixels(png) + ": " + target.icon);
	}
	if (png.alpha) return Result.err("icon of '" + target.name + "' must have no alpha channel, which the App Store refuses: " + target.icon);
	return Result.ok(null);
}

function checkLayer(field: string, target: Target, source: string, root: string): Result<void, string> {
	if (source == "") return Result.ok(null);
	const png = try checkPng("android.adaptiveIcon." + field, target, source, root);
	if (png.width != png.height) {
		return Result.err("android.adaptiveIcon." + field + " of '" + target.name + "' must be square, got " + pixels(png) + ": " + source);
	}
	return Result.ok(null);
}

export function iconImages(graph: Graph, root: string): Result<Vec<CopiedFile>, string> {
	let images: Vec<CopiedFile> = [];
	let checked: Vec<string> = [];
	for (const target of graph.targets) {
		if (target.icon == "") continue;
		if (!checked.includes(target.icon)) try checkIcon(target, root);
		checked.push(target.icon);
		if (target.platform() == Platform.Ios) images.push(iosIconImage(target));
		if (target.platform() != Platform.Android) continue;
		try checkLayer("foreground", target, target.android.adaptiveIcon.foreground, root);
		try checkLayer("monochrome", target, target.android.adaptiveIcon.monochrome, root);
		for (const image of androidIconImages(target)) images.push(image);
	}
	return Result.ok(images);
}
