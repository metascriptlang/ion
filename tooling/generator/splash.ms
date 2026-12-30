import { Graph, Target, Platform } from "./description";
import { GeneratedFile, CopiedFile, resources, plainTheme, splashTheme } from "./gradle";
import { assetCatalog, catalogInfo, splashStoryboard } from "./xcode";
import { checkPng } from "./icon";

export struct SplashScreens {
	files: Vec<GeneratedFile>;
	images: Vec<CopiedFile>;
}

const xmlHeader = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n";
const androidNamespace = "xmlns:android=\"http://schemas.android.com/apk/res/android\"";

// Android 12's splash icon without a background of its own: a 288dp canvas whose middle circle of 192dp shows.
const iconCanvas = 288;
const iconCircle = 192;

function style(items: Vec<string>): string {
	return xmlHeader + "<resources>\n\t<style name=\"" + splashTheme + "\" parent=\"" + plainTheme + "\">\n" +
		items.map((item) => "\t\t<item name=\"android:" + item + "</item>\n").join("") + "\t</style>\n</resources>\n";
}

function inset(size: number): string {
	return "\"" + ((iconCanvas - size) / 2 / iconCanvas * 100).toFixed(3) + "%\"";
}

export function androidSplash(target: Target, imageHeight: number): Vec<GeneratedFile> {
	const splash = target.splash;
	const width = splash.imageWidth;
	const picture = splash.image != "";
	const files: Vec<GeneratedFile> = [
		{ path: resources + "values/splash.xml", content: xmlHeader + "<resources>\n\t<color name=\"splash_background\">" + splash.backgroundColor + "</color>\n</resources>\n" },
		{ path: resources + "values/theme.xml", content: style(["windowBackground\">" + (picture ? "@drawable/splash" : "@color/splash_background")]) },
		{
			path: resources + "values-v31/theme.xml",
			content: style([
				"windowBackground\">@color/splash_background",
				"windowSplashScreenBackground\">@color/splash_background",
				"windowSplashScreenAnimatedIcon\">" + (picture ? "@drawable/splash_icon" : "@android:color/transparent"),
				"windowSplashScreenBehavior\">icon_preferred",
			]),
		},
	];
	if (!picture) return files;
	return [
		...files,
		{
			path: resources + "drawable/splash.xml",
			content: xmlHeader + "<layer-list " + androidNamespace + ">\n\t<item android:drawable=\"@color/splash_background\" />\n" +
				"\t<item android:drawable=\"@drawable/splash_image\" android:gravity=\"center\" android:width=\"" + width.toString() + "dp\" android:height=\"" + imageHeight.toFixed(3) + "dp\" />\n</layer-list>\n",
		},
		{
			path: resources + "drawable-v31/splash_icon.xml",
			content: xmlHeader + "<inset " + androidNamespace + " android:drawable=\"@drawable/splash_image\"\n" +
				"\tandroid:insetLeft=" + inset(width) + " android:insetRight=" + inset(width) + "\n" +
				"\tandroid:insetTop=" + inset(imageHeight) + " android:insetBottom=" + inset(imageHeight) + " />\n",
		},
	];
}

function channels(color: string): string {
	const digits = color.toLowerCase().slice(1).split("").map((digit) => "0123456789abcdef".indexOf(digit));
	const step = digits.length / 3;
	const channel = (index: int32): string => {
		const level: number = digits[index * step] * 16 + digits[index * step + step - 1];
		return (level / 255).toString();
	};
	return "red=\"" + channel(0) + "\" green=\"" + channel(1) + "\" blue=\"" + channel(2) + "\"";
}

export function iosSplash(target: Target, imageHeight: number): Vec<GeneratedFile> {
	const width = target.splash.imageWidth.toString();
	const height = imageHeight.toFixed(3);
	const picture = target.splash.image != "";
	const imageView = `<subviews><imageView userInteractionEnabled="NO" contentMode="scaleToFill" image="Splash" translatesAutoresizingMaskIntoConstraints="NO" id="Ion-im-age">
	<rect key="frame" x="0.0" y="0.0" width="${width}" height="${height}"/>
	<constraints><constraint firstAttribute="width" constant="${width}" id="Ion-wi-dth"/><constraint firstAttribute="height" constant="${height}" id="Ion-he-ght"/></constraints>
</imageView></subviews>
`;
	const centred = `<constraints><constraint firstItem="Ion-im-age" firstAttribute="centerX" secondItem="Ion-vi-ew0" secondAttribute="centerX" id="Ion-ce-ntX"/><constraint firstItem="Ion-im-age" firstAttribute="centerY" secondItem="Ion-vi-ew0" secondAttribute="centerY" id="Ion-ce-ntY"/></constraints>
`;
	const storyboard: GeneratedFile = {
		path: splashStoryboard(target) + ".storyboard",
		content: `<?xml version="1.0" encoding="UTF-8"?>
<document type="com.apple.InterfaceBuilder3.CocoaTouch.Storyboard.XIB" version="3.0" toolsVersion="13122.16" targetRuntime="iOS.CocoaTouch" propertyAccessControl="none" useAutolayout="YES" launchScreen="YES" useTraitCollections="YES" useSafeAreas="YES" colorMatched="YES" initialViewController="Ion-co-ntr">
<dependencies><plugIn identifier="com.apple.InterfaceBuilder.IBCocoaTouchPlugin" version="13104.12"/></dependencies>
<scenes><scene sceneID="Ion-sc-ene"><objects>
<viewController id="Ion-co-ntr" sceneMemberID="viewController"><view key="view" contentMode="scaleToFill" id="Ion-vi-ew0">
<rect key="frame" x="0.0" y="0.0" width="393" height="852"/>
<autoresizingMask key="autoresizingMask" widthSizable="YES" heightSizable="YES"/>
${picture ? imageView : ""}<color key="backgroundColor" ${channels(target.splash.backgroundColor)} alpha="1" colorSpace="custom" customColorSpace="sRGB"/>
${picture ? centred : ""}</view></viewController>
<placeholder placeholderIdentifier="IBFirstResponder" id="Ion-re-spo" sceneMemberID="firstResponder"/>
</objects></scene></scenes>
${picture ? `<resources><image name="Splash" width="${width}" height="${height}"/></resources>\n` : ""}</document>
`,
	};
	if (!picture) return [storyboard];
	return [
		storyboard,
		{
			path: assetCatalog(target) + "/Splash.imageset/Contents.json",
			content: "{ \"images\": [{ \"filename\": \"Splash.png\", \"idiom\": \"universal\" }], " + catalogInfo + " }\n",
		},
	];
}

export function splashScreens(graph: Graph, root: string): Result<SplashScreens, string> {
	let result: SplashScreens = { files: [], images: [] };
	for (const target of graph.targets) {
		const splash = target.splash;
		if (splash.backgroundColor == "") continue;
		const android = target.platform() == Platform.Android;
		let height: number = 0;
		if (splash.image != "") {
			const png = try checkPng("splash.image", target, splash.image, root);
			const width: number = splash.imageWidth;
			height = width * png.height / png.width;
			const diagonal = Math.sqrt(width * width + height * height);
			if (android && diagonal > iconCircle) {
				return Result.err(
					"splash.imageWidth of '" + target.name + "' is " + splash.imageWidth.toString() + ", and Android 12 cuts a splash picture to a circle of " +
					iconCircle.toString() + "dp: the corners of " + splash.image + " fit up to " + Math.floor(width * iconCircle / diagonal).toString(),
				);
			}
			result.images.push({ path: android ? resources + "drawable-nodpi/splash_image.png" : assetCatalog(target) + "/Splash.imageset/Splash.png", source: splash.image });
		}
		for (const file of android ? androidSplash(target, height) : iosSplash(target, height)) result.files.push(file);
	}
	return Result.ok(result);
}
