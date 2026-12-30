import { Graph, Target, Platform, PlacedFile, platformName, Orientation } from "./description";
import { join } from "std/fs/path";

export struct GeneratedFile {
	path: string;
	content: string;
}

export struct CopiedFile {
	path: string;
	source: string;
}

export const nativeLibrary = "metascript";
export const wrapperFiles: Vec<string> = ["gradlew", "gradlew.bat", "gradle/wrapper/gradle-wrapper.jar"];

const bootstrapPackage = "dev.metascript.app";
const assetsSourceFile = "ionAssets.c";

// Defines what Ion's src/platform/android/core reads, the AAssetManager (resource.c, audio.c) and the app's data
// directory (paths.c); MainActivity hands both over before start.
function assetsSource(): string {
	return lines([
		"#include <jni.h>",
		"#include <android/asset_manager_jni.h>",
		"#include <string.h>",
		"",
		"AAssetManager *ionAndroidAssets;",
		"char *ionAndroidDataDir;",
		"static jobject assetsReference;",
		"",
		"JNIEXPORT void JNICALL Java_" + bootstrapPackage.replaceAll(".", "_") + "_NativeApp_assets(JNIEnv *env, jclass cls, jobject assets, jstring dataDir) {",
		"\t(void)cls;",
		"\tif (assetsReference) (*env)->DeleteGlobalRef(env, assetsReference);",
		"\tassetsReference = (*env)->NewGlobalRef(env, assets);",
		"\tionAndroidAssets = AAssetManager_fromJava(env, assetsReference);",
		"\tif (ionAndroidDataDir) return;",
		"\tconst char *path = (*env)->GetStringUTFChars(env, dataDir, NULL);",
		"\tif (!path) return;",
		"\tionAndroidDataDir = strdup(path);",
		"\t(*env)->ReleaseStringUTFChars(env, dataDir, path);",
		"}",
	]);
}
const bootstrapPath = "app/src/main/java/dev/metascript/app/";

function groovy(value: string): string {
	return "'" + value.replaceAll("\\", "\\\\").replaceAll("'", "\\'") + "'";
}

function stringResource(value: string): string {
	const text = value.replaceAll("\\", "\\\\").replaceAll("\"", "\\\"").replaceAll("'", "\\'")
		.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;");
	return text.startsWith("@") || text.startsWith("?") ? "\\" + text : text;
}

function lines(values: Vec<string>): string {
	return values.join("\n") + "\n";
}

function numeric(value: string): boolean {
	if (value == "") return false;
	for (let i = 0; i < value.byteLength; i += 1) {
		const c = value.byteAt(i);
		if (c < 48 || c > 57) return false;
	}
	return true;
}

function validApplicationId(value: string): boolean {
	const segments = value.split(".");
	if (segments.length < 2) return false;
	for (const segment of segments) {
		if (segment == "") return false;
		for (let i = 0; i < segment.byteLength; i += 1) {
			const c = segment.byteAt(i);
			const letter = (c >= 65 && c <= 90) || (c >= 97 && c <= 122);
			if (letter || (i > 0 && ((c >= 48 && c <= 57) || c == 95))) continue;
			return false;
		}
	}
	return true;
}

function validate(target: Target): Result<void, string> {
	const name = "Android target '" + target.name + "'";
	const settings = target.android;
	if (target.deploymentTarget != "") {
		return Result.err(name + " sets deploymentTarget '" + target.deploymentTarget + "'; set android.minSdk instead");
	}
	if (settings.minSdk < 23) return Result.err(name + " needs minSdk >= 23, got " + settings.minSdk.toString());
	if (settings.targetSdk < settings.minSdk || settings.compileSdk < settings.targetSdk) {
		return Result.err(
			name + " needs minSdk <= targetSdk <= compileSdk, got " + settings.minSdk.toString() + " <= " +
			settings.targetSdk.toString() + " <= " + settings.compileSdk.toString(),
		);
	}
	if (settings.abi != "arm64-v8a") return Result.err(name + " has unsupported ABI '" + settings.abi + "' (supported: arm64-v8a)");
	const ndk = settings.ndkVersion.split(".");
	if (ndk.length != 3 || !numeric(ndk[0]) || !numeric(ndk[1]) || !numeric(ndk[2])) {
		return Result.err(name + " has malformed ndkVersion '" + settings.ndkVersion + "' (expected major.minor.build)");
	}
	if (parseInt(ndk[0]) < 28) {
		return Result.err(name + " needs NDK 28 or newer for 16 KiB page alignment, got '" + settings.ndkVersion + "'");
	}
	if (settings.javaVersion < 17) return Result.err(name + " needs Java 17 or newer, got " + settings.javaVersion.toString());
	if (!validApplicationId(target.bundleId)) return Result.err(name + " has invalid applicationId '" + target.bundleId + "'");
	for (let i = 0; i < settings.permissions.length; i += 1) {
		const permission = settings.permissions[i];
		if (!validApplicationId(permission)) {
			return Result.err(name + " has invalid permission '" + permission + "' (expected a full name such as android.permission.CAMERA)");
		}
		for (let j = 0; j < i; j += 1) {
			if (settings.permissions[j] == permission) return Result.err(name + " declares permission '" + permission + "' twice");
		}
	}
	return Result.ok(null);
}

function defineList(target: Target): string {
	let flags: Vec<string> = [];
	for (const define of target.defines) flags.push(groovy("-d:" + define));
	return "[" + flags.join(", ") + "]";
}

function settingsGradle(name: string, compiler: string, entry: string, defines: string): string {
	return lines([
		"pluginManagement {",
		"\trepositories {",
		"\t\tgoogle()",
		"\t\tmavenCentral()",
		"\t\tgradlePluginPortal()",
		"\t}",
		"}",
		"",
		"dependencyResolutionManagement {",
		"\trepositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)",
		"\trepositories {",
		"\t\tgoogle()",
		"\t\tmavenCentral()",
		"\t}",
		"}",
		"",
		"rootProject.name = " + groovy(name),
		"include(':app')",
		"",
		"def mscCompiler = " + groovy(compiler),
		"def mscEntry = " + groovy(entry),
		"def mscDefines = " + defines,
		"def androidLibraries = new File(settingsDir, 'build/metascript/androidLibraries.txt')",
		"def checkDirectory = new File(settingsDir, 'build/metascript/check')",
		"if (!androidLibraries.isFile() || androidLibraries.readLines().any { !new File(it).isDirectory() }) {",
		"\tandroidLibraries.delete()",
		"\tif (!(checkDirectory.isDirectory() || checkDirectory.mkdirs())) throw new GradleException(\"MetaScript: cannot create ${checkDirectory}\")",
		"\tdef check = providers.exec {",
		"\t\tworkingDir(checkDirectory)",
		"\t\tcommandLine(mscCompiler, 'check', mscEntry, '--os=android', '--cpu=arm64', \"-d:ionAndroidLibraries=${androidLibraries}\", '--no-color', *mscDefines)",
		"\t\tignoreExitValue = true",
		"\t}",
		"\tif (check.result.get().exitValue != 0) {",
		"\t\tandroidLibraries.delete()",
		"\t\tthrow new GradleException(\"MetaScript: msc check failed\\n\" + check.standardOutput.asText.get() + check.standardError.asText.get())",
		"\t}",
		"\tandroidLibraries.append('')",
		"}",
		"gradle.ext.androidLibraryList = androidLibraries",
		"gradle.ext.androidLibraryPaths = androidLibraries.readLines().unique().sort()",
		"gradle.ext.androidLibraries = []",
		"gradle.androidLibraryPaths.each { path ->",
		"\tString name = ':' + path.replaceAll('[^A-Za-z0-9]+', '-').replaceAll('^-|-$', '')",
		"\tif (gradle.androidLibraries.contains(name)) throw new GradleException(\"MetaScript: two Android libraries map to the Gradle project ${name}\")",
		"\tinclude(name)",
		"\tproject(name).projectDir = new File(path)",
		"\tgradle.androidLibraries << name",
		"}",
	]);
}

function rootGradle(target: Target): string {
	const settings = target.android;
	const java = "JavaVersion.VERSION_" + settings.javaVersion.toString();
	return lines([
		"plugins {",
		"\tid 'com.android.application' version '9.1.0' apply false",
		"\tid 'com.android.library' version '9.1.0' apply false",
		"}",
		"",
		"subprojects {",
		"\tif (path == ':app') return",
		"\tlayout.buildDirectory = rootProject.layout.buildDirectory.dir(\"androidLibraries/${name}\")",
		"\tFile packaged = project(':app').layout.buildDirectory.dir('outputs').get().asFile",
		"\ttasks.withType(JavaCompile).configureEach { compile ->",
		"\t\tString variant = compile.name.replaceFirst('^compile', '').replaceFirst('JavaWithJavac$', '').uncapitalize()",
		"\t\tcompile.doFirst {",
		"\t\t\tnew File(packaged, \"apk/${variant}\").deleteDir()",
		"\t\t\tnew File(packaged, \"bundle/${variant}\").deleteDir()",
		"\t\t}",
		"\t}",
		"\tplugins.withId('com.android.library') {",
		"\t\tandroid {",
		"\t\t\tcompileSdk = " + settings.compileSdk.toString(),
		"\t\t\tdefaultConfig {",
		"\t\t\t\tminSdk = " + settings.minSdk.toString(),
		"\t\t\t}",
		"\t\t\tcompileOptions {",
		"\t\t\t\tsourceCompatibility = " + java,
		"\t\t\t\ttargetCompatibility = " + java,
		"\t\t\t}",
		"\t\t}",
		"\t}",
		"}",
	]);
}

function appGradle(target: Target, files: Vec<PlacedFile>, root: string, compiler: string): string {
	const settings = target.android;
	let entries: Vec<string> = [];
	for (const placed of files) {
		if (placed.target == target.name) entries.push(groovy(placed.destination) + ": " + groovy(join(root, placed.source)));
	}
	const placements = entries.length == 0 ? ":" : entries.join(", ");
	const java = "JavaVersion.VERSION_" + settings.javaVersion.toString();
	return lines([
		"import com.android.build.api.artifact.SingleArtifact",
		"import javax.inject.Inject",
		"",
		"plugins {",
		"\tid 'com.android.application'",
		"}",
		"",
		"def mscCompiler = " + groovy(compiler),
		"def mscEntry = " + groovy(root + "/" + target.entry),
		"def mscMinSdk = " + settings.minSdk.toString(),
		"def mscDefines = " + defineList(target),
		"",
		"abstract class MetaScriptLibrary extends DefaultTask {",
		"\t@Input abstract Property<String> getCompiler()",
		"\t@Input abstract Property<String> getEntry()",
		"\t@Input abstract Property<Integer> getMinSdk()",
		"\t@Input abstract Property<Boolean> getRelease()",
		"\t@Input abstract Property<Boolean> getStrip()",
		"\t@Input abstract ListProperty<String> getDefines()",
		"\t@InputFile abstract RegularFileProperty getAssetsSource()",
		"\t@Internal abstract DirectoryProperty getNdkDirectory()",
		"\t@Internal abstract DirectoryProperty getWorkDirectory()",
		"\t@OutputDirectory abstract DirectoryProperty getOutputDirectory()",
		"\t@Internal abstract ConfigurableFileCollection getPackagedOutputs()",
		"\t@Input abstract ListProperty<String> getIncludedLibraries()",
		"\t@Internal abstract RegularFileProperty getLibraryList()",
		"\t@Inject abstract ExecOperations getExecOperations()",
		"",
		"\tstatic String ndkHost() {",
		"\t\tString os = System.getProperty('os.name').toLowerCase()",
		"\t\tString host = os.contains('mac') ? 'darwin-x86_64' : os.contains('linux') ? 'linux-x86_64' : os.contains('windows') ? 'windows-x86_64' : null",
		"\t\tif (host == null) throw new GradleException(\"MetaScript: unsupported Android build host: ${os}\")",
		"\t\treturn host",
		"\t}",
		"",
		"\tstatic File ndkTool(File ndk, String name) {",
		"\t\tString host = ndkHost()",
		"\t\tString suffix = host == 'windows-x86_64' ? (name.endsWith('-clang') ? '.cmd' : '.exe') : ''",
		"\t\treturn new File(ndk, \"toolchains/llvm/prebuilt/${host}/bin/${name}${suffix}\")",
		"\t}",
		"",
		"\t@TaskAction",
		"\tvoid compile() {",
		"\t\tFile output = outputDirectory.get().asFile",
		"\t\tFile abi = new File(output, 'arm64-v8a')",
		"\t\tFile work = workDirectory.get().asFile",
		"\t\tif (!(abi.isDirectory() || abi.mkdirs()) || !(work.isDirectory() || work.mkdirs())) throw new GradleException(\"MetaScript: cannot create ${abi} and ${work}\")",
		"\t\tFile clang = ndkTool(ndkDirectory.get().asFile, \"aarch64-linux-android${minSdk.get()}-clang\".toString())",
		"\t\tif (!clang.isFile()) throw new GradleException(\"MetaScript: NDK clang wrapper does not exist: ${clang}\")",
		"\t\tFile assetsObject = new File(work, 'ionAssets.o')",
		"\t\texecOperations.exec { commandLine(clang.path, '-c', '-fPIC', assetsSource.get().asFile.path, '-o', assetsObject.path) }",
		"\t\tFile declared = new File(work, 'androidLibraries.txt')",
		"\t\tdeclared.delete()",
		"\t\tList<String> command = [compiler.get(), 'build', entry.get(), '--os=android', '--cpu=arm64', '--app=lib',",
		"\t\t\t\"--cc=${clang}\".toString(), \"--output=${new File(abi, 'lib" + nativeLibrary + ".so')}\".toString(), '--no-color',",
		"\t\t\t\"--link=${assetsObject}\".toString(), '--passL=-landroid', \"-d:ionAndroidLibraries=${declared}\".toString()]",
		"\t\tif (release.get()) command += '--release'",
		"\t\tif (strip.get()) command += '--strip'",
		"\t\tcommand += defines.get()",
		"\t\ttry {",
		"\t\t\texecOperations.exec {",
		"\t\t\t\tworkingDir(work)",
		"\t\t\t\tcommandLine(command)",
		"\t\t\t}",
		"\t\t} catch (Exception failure) {",
		"\t\t\toutput.deleteDir()",
		"\t\t\tpackagedOutputs.files.each { it.deleteDir() }",
		"\t\t\tthrow failure",
		"\t\t}",
		"\t\tList<String> libraries = declared.isFile() ? declared.readLines().unique().sort() : []",
		"\t\tif (libraries != includedLibraries.get()) {",
		"\t\t\tlibraryList.get().asFile.text = libraries.collect { it + '\\n' }.join('')",
		"\t\t\tpackagedOutputs.files.each { it.deleteDir() }",
		"\t\t\tthrow new GradleException(\"MetaScript: the androidLibrary declarations changed from ${includedLibraries.get()} to ${libraries}; run the build again\")",
		"\t\t}",
		"\t}",
		"}",
		"",
		"abstract class NativeClassCheck extends DefaultTask {",
		"\t@InputFile abstract RegularFileProperty getMapping()",
		"\t@InputDirectory abstract DirectoryProperty getLibraryDirectory()",
		"\t@Internal abstract DirectoryProperty getNdkDirectory()",
		"\t@Internal abstract ConfigurableFileCollection getPackagedOutputs()",
		"\t@Inject abstract ExecOperations getExecOperations()",
		"",
		"\tstatic String jniClass(String symbol) {",
		"\t\tString mangled = symbol.substring('Java_'.length())",
		"\t\tStringBuilder name = new StringBuilder()",
		"\t\tint i = 0",
		"\t\twhile (i < mangled.length()) {",
		"\t\t\tString next = mangled.substring(i + 1, Math.min(i + 2, mangled.length()))",
		"\t\t\tString after = mangled.substring(Math.min(i + 2, mangled.length()), Math.min(i + 3, mangled.length()))",
		"\t\t\tif (mangled.charAt(i) != '_' as char) {",
		"\t\t\t\tname.append(mangled.charAt(i))",
		"\t\t\t\ti += 1",
		"\t\t\t} else if (next == '1') {",
		"\t\t\t\tname.append('_')",
		"\t\t\t\ti += 2",
		"\t\t\t} else if (next == '0') {",
		"\t\t\t\tname.append((char) Integer.parseInt(mangled.substring(i + 2, i + 6), 16))",
		"\t\t\t\ti += 6",
		"\t\t\t} else if (next == '_' && after != '0' && after != '1') {",
		"\t\t\t\tbreak",
		"\t\t\t} else {",
		"\t\t\t\tname.append('.')",
		"\t\t\t\ti += 1",
		"\t\t\t}",
		"\t\t}",
		"\t\tString method = name.toString()",
		"\t\treturn method.substring(0, method.lastIndexOf('.'))",
		"\t}",
		"",
		"\t@TaskAction",
		"\tvoid verify() {",
		"\t\tFile nm = MetaScriptLibrary.ndkTool(ndkDirectory.get().asFile, 'llvm-nm')",
		"\t\tFile library = new File(libraryDirectory.get().asFile, 'arm64-v8a/lib" + nativeLibrary + ".so')",
		"\t\tdef symbols = new ByteArrayOutputStream()",
		"\t\texecOperations.exec {",
		"\t\t\tcommandLine(nm.path, '-D', '--defined-only', '--format=just-symbols', library.path)",
		"\t\t\tstandardOutput = symbols",
		"\t\t}",
		"\t\tMap<String, String> kept = [:]",
		"\t\tmapping.get().asFile.eachLine { line ->",
		"\t\t\tdef entry = line =~ /^(\\S+) -> (\\S+):$/",
		"\t\t\tif (entry) kept[entry[0][1]] = entry[0][2]",
		"\t\t}",
		"\t\tList<String> problems = []",
		"\t\tsymbols.toString().readLines().findAll { it.startsWith('Java_') }.each { symbol ->",
		"\t\t\tString owner = jniClass(symbol)",
		"\t\t\tString implemented = \"${library.name} implements its native method ${symbol}\"",
		"\t\t\tif (!kept.containsKey(owner)) problems << \"R8 removed ${owner}, but ${implemented}\".toString()",
		"\t\t\telse if (kept[owner] != owner) problems << \"R8 renamed ${owner} to ${kept[owner]}, but ${implemented}\".toString()",
		"\t\t}",
		"\t\tif (!problems.isEmpty()) {",
		"\t\t\tpackagedOutputs.files.each { it.deleteDir() }",
		"\t\t\tthrow new GradleException(\"MetaScript: \" + problems.unique().join('\\n') +",
		"\t\t\t\t'\\nKeep each class, by name, in the consumer keep rules of the Android library that declares it.')",
		"\t\t}",
		"\t}",
		"}",
		"",
		"abstract class IonAssets extends DefaultTask {",
		"\t@Input abstract MapProperty<String, String> getPlacements()",
		"\t@OutputDirectory abstract DirectoryProperty getOutputDirectory()",
		"\t@Inject abstract FileSystemOperations getFiles()",
		"",
		"\t@TaskAction",
		"\tvoid copy() {",
		"\t\tFile output = outputDirectory.get().asFile",
		"\t\toutput.deleteDir()",
		"\t\tplacements.get().each { destination, source ->",
		"\t\t\tFile from = new File(source)",
		"\t\t\tFile to = new File(output, destination)",
		"\t\t\tif (!from.exists()) throw new GradleException(\"MetaScript: asset does not exist: ${from}\")",
		"\t\t\tfiles.copy {",
		"\t\t\t\tit.from(from)",
		"\t\t\t\tit.into(from.isDirectory() ? to : to.parentFile)",
		"\t\t\t\tif (from.isFile()) it.rename { to.name }",
		"\t\t\t}",
		"\t\t}",
		"\t}",
		"}",
		"",
		"def ionAssetPlacements = [" + placements + "]",
		"",
		"def signingInputs = [",
		"\tstoreFile: ['ion.android.storeFile', 'ION_ANDROID_STORE_FILE'],",
		"\tstorePassword: ['ion.android.storePassword', 'ION_ANDROID_STORE_PASSWORD'],",
		"\tkeyAlias: ['ion.android.keyAlias', 'ION_ANDROID_KEY_ALIAS'],",
		"\tkeyPassword: ['ion.android.keyPassword', 'ION_ANDROID_KEY_PASSWORD'],",
		"]",
		"def signing = signingInputs.collectEntries { key, names ->",
		"\t[key, providers.gradleProperty(names[0]).orElse(providers.environmentVariable(names[1])).getOrNull()]",
		"}",
		"def missingSigning = signingInputs.findAll { key, names -> !signing[key] }.collect { key, names -> \"${names[1]} (or -P${names[0]})\".toString() }",
		"",
		"android {",
		"\tnamespace = '" + bootstrapPackage + "'",
		"\tcompileSdk = " + settings.compileSdk.toString(),
		"\tndkVersion = " + groovy(settings.ndkVersion),
		"",
		"\tdefaultConfig {",
		"\t\tapplicationId = " + groovy(target.bundleId),
		"\t\tminSdk = " + settings.minSdk.toString(),
		"\t\ttargetSdk = " + settings.targetSdk.toString(),
		"\t\tversionCode = 1",
		"\t\tversionName = '1.0'",
		"\t\tndk {",
		"\t\t\tabiFilters " + groovy(settings.abi),
		"\t\t}",
		"\t}",
		"",
		"\tsigningConfigs {",
		"\t\trelease {",
		"\t\t\tif (missingSigning.isEmpty()) {",
		"\t\t\t\tstoreFile = file(signing.storeFile)",
		"\t\t\t\tstorePassword = signing.storePassword",
		"\t\t\t\tkeyAlias = signing.keyAlias",
		"\t\t\t\tkeyPassword = signing.keyPassword",
		"\t\t\t}",
		"\t\t}",
		"\t}",
		"",
		"\tbuildTypes {",
		"\t\trelease {",
		"\t\t\tminifyEnabled = true",
		"\t\t\tproguardFiles getDefaultProguardFile('proguard-android-optimize.txt'), 'proguard-rules.pro'",
		"\t\t\tsigningConfig = signingConfigs.release",
		"\t\t}",
		"\t\tprofile {",
		"\t\t\tinitWith debug",
		"\t\t\tmatchingFallbacks = ['debug', 'release']",
		"\t\t}",
		"\t}",
		"",
		"\tcompileOptions {",
		"\t\tsourceCompatibility = " + java,
		"\t\ttargetCompatibility = " + java,
		"\t}",
		"}",
		"",
		"dependencies {",
		"\tgradle.androidLibraries.each { implementation project(it) }",
		"}",
		"",
		"tasks.register('verifyReleaseSigning') {",
		"\tdoLast {",
		"\t\tif (!missingSigning.isEmpty()) throw new GradleException(\"Release signing is missing ${missingSigning.join(', ')}\")",
		"\t}",
		"}",
		"tasks.matching { it.name == 'preReleaseBuild' }.configureEach { dependsOn 'verifyReleaseSigning' }",
		"",
		"androidComponents {",
		"\tonVariants(selector().all()) { variant ->",
		"\t\tdef library = tasks.register(\"compileMetaScript${variant.name.capitalize()}\", MetaScriptLibrary) {",
		"\t\t\tcompiler = mscCompiler",
		"\t\t\tentry = mscEntry",
		"\t\t\tminSdk = mscMinSdk",
		"\t\t\tdefines = mscDefines",
		"\t\t\trelease = variant.buildType in ['release', 'profile']",
		"\t\t\tstrip = variant.buildType == 'release'",
		"\t\t\tassetsSource = layout.projectDirectory.file('" + assetsSourceFile + "')",
		"\t\t\tndkDirectory = androidComponents.sdkComponents.ndkDirectory",
		"\t\t\tincludedLibraries = gradle.androidLibraryPaths",
		"\t\t\tlibraryList = gradle.androidLibraryList",
		"\t\t\tworkDirectory = layout.buildDirectory.dir(\"metascript/${variant.name}\")",
		"\t\t\tpackagedOutputs.from(layout.buildDirectory.dir(\"outputs/apk/${variant.name}\"), layout.buildDirectory.dir(\"outputs/bundle/${variant.name}\"))",
		"\t\t\toutputs.upToDateWhen { false }",
		"\t\t\tif (variant.buildType == 'release') dependsOn('verifyReleaseSigning')",
		"\t\t}",
		"\t\tvariant.sources.jniLibs.addGeneratedSourceDirectory(library) { it.outputDirectory }",
		"\t\tdef assets = tasks.register(\"copyIonAssets${variant.name.capitalize()}\", IonAssets) {",
		"\t\t\tplacements = ionAssetPlacements",
		"\t\t\toutputDirectory = layout.buildDirectory.dir(\"ionAssets/${variant.name}\")",
		"\t\t\toutputs.upToDateWhen { false }",
		"\t\t}",
		"\t\tvariant.sources.assets.addGeneratedSourceDirectory(assets) { it.outputDirectory }",
		"\t\tif (variant.buildType == 'release') {",
		"\t\t\tdef nativeClasses = tasks.register(\"verifyNativeClasses${variant.name.capitalize()}\", NativeClassCheck) {",
		"\t\t\t\tmapping = variant.artifacts.get(SingleArtifact.OBFUSCATION_MAPPING_FILE.INSTANCE)",
		"\t\t\t\tlibraryDirectory = library.flatMap { it.outputDirectory }",
		"\t\t\t\tndkDirectory = androidComponents.sdkComponents.ndkDirectory",
		"\t\t\t\tpackagedOutputs.from(layout.buildDirectory.dir(\"outputs/apk/${variant.name}\"), layout.buildDirectory.dir(\"outputs/bundle/${variant.name}\"))",
		"\t\t\t}",
		"\t\t\tdef packaging = [\"assemble${variant.name.capitalize()}\".toString(), \"bundle${variant.name.capitalize()}\".toString()]",
		"\t\t\ttasks.matching { it.name in packaging }.configureEach { dependsOn nativeClasses }",
		"\t\t}",
		"\t}",
		"}",
	]);
}

// Expo's `scheme` adds the same filter: every scheme in one VIEW + BROWSABLE filter on the activity.
function schemeFilter(schemes: Vec<string>): Vec<string> {
	if (schemes.length == 0) return [];
	let filter: Vec<string> = [
		"\t\t\t<intent-filter>",
		"\t\t\t\t<action android:name=\"android.intent.action.VIEW\" />",
		"\t\t\t\t<category android:name=\"android.intent.category.DEFAULT\" />",
		"\t\t\t\t<category android:name=\"android.intent.category.BROWSABLE\" />",
	];
	for (const scheme of schemes) filter.push("\t\t\t\t<data android:scheme=\"" + scheme + "\" />");
	filter.push("\t\t\t</intent-filter>");
	return filter;
}

const internetPermission = "android.permission.INTERNET";

function usesPermissions(declared: Vec<string>): Vec<string> {
	let written: Vec<string> = ["\t<uses-permission android:name=\"" + internetPermission + "\" />"];
	for (const permission of declared) {
		if (permission != internetPermission) written.push("\t<uses-permission android:name=\"" + permission + "\" />");
	}
	return written;
}

function screenOrientation(orientation: Orientation): Vec<string> {
	return match (orientation) {
		Orientation.Any => [],
		Orientation.Portrait => ["\t\t\tandroid:screenOrientation=\"sensorPortrait\""],
		Orientation.Landscape => ["\t\t\tandroid:screenOrientation=\"sensorLandscape\""],
	};
}

export const resources = "app/src/main/res/";
export const plainTheme = "@android:style/Theme.Material.Light.NoActionBar";
export const splashTheme = "SplashTheme";

export function androidIconImages(target: Target): Vec<CopiedFile> {
	const layers = target.android.adaptiveIcon;
	let images: Vec<CopiedFile> = [{ path: resources + "mipmap-nodpi/app_icon.png", source: target.icon }];
	if (layers.foreground != "") images.push({ path: resources + "mipmap-nodpi/ic_launcher_foreground.png", source: layers.foreground });
	if (layers.monochrome != "") images.push({ path: resources + "mipmap-nodpi/ic_launcher_monochrome.png", source: layers.monochrome });
	return images;
}

// `ic_launcher` is the icon itself below API 26, which has no adaptive icons, and the adaptive icon from there on.
function iconResources(target: Target): Vec<GeneratedFile> {
	if (target.icon == "") return [];
	const layers = target.android.adaptiveIcon;
	return [
		{
			path: resources + "values/icon.xml",
			content: lines([
				"<?xml version=\"1.0\" encoding=\"utf-8\"?>",
				"<resources>",
				"\t<color name=\"ic_launcher_background\">" + layers.background + "</color>",
				"\t<item type=\"mipmap\" name=\"ic_launcher\">@mipmap/app_icon</item>",
				"</resources>",
			]),
		},
		{
			path: resources + "mipmap-anydpi-v26/ic_launcher.xml",
			content: lines([
				"<?xml version=\"1.0\" encoding=\"utf-8\"?>",
				"<adaptive-icon xmlns:android=\"http://schemas.android.com/apk/res/android\">",
				"\t<background android:drawable=\"@color/ic_launcher_background\" />",
				...(layers.foreground != "" ? ["\t<foreground android:drawable=\"@mipmap/ic_launcher_foreground\" />"] :
					["\t<foreground>", "\t\t<inset android:drawable=\"@mipmap/app_icon\" android:inset=\"16.67%\" />", "\t</foreground>"]),
				...(layers.monochrome != "" ? ["\t<monochrome android:drawable=\"@mipmap/ic_launcher_monochrome\" />"] : []),
				"</adaptive-icon>",
			]),
		},
	];
}

function manifest(target: Target): string {
	return lines([
		"<?xml version=\"1.0\" encoding=\"utf-8\"?>",
		"<manifest xmlns:android=\"http://schemas.android.com/apk/res/android\">",
		...usesPermissions(target.android.permissions),
		"\t<application",
		"\t\tandroid:allowBackup=\"false\"",
		...(target.icon != "" ? ["\t\tandroid:icon=\"@mipmap/ic_launcher\""] : []),
		"\t\tandroid:label=\"@string/app_name\"",
		"\t\tandroid:supportsRtl=\"true\"",
		"\t\tandroid:theme=\"" + (target.splash.backgroundColor != "" ? "@style/" + splashTheme : plainTheme) + "\">",
		"\t\t<activity",
		"\t\t\tandroid:name=\"" + bootstrapPackage + ".MainActivity\"",
		"\t\t\tandroid:configChanges=\"orientation|screenSize|screenLayout|smallestScreenSize|density|keyboard|keyboardHidden|navigation|uiMode\"",
		"\t\t\tandroid:launchMode=\"singleTask\"",
		...screenOrientation(target.orientation),
		"\t\t\tandroid:exported=\"true\">",
		"\t\t\t<intent-filter>",
		"\t\t\t\t<action android:name=\"android.intent.action.MAIN\" />",
		"\t\t\t\t<category android:name=\"android.intent.category.LAUNCHER\" />",
		"\t\t\t</intent-filter>",
		...schemeFilter(target.urlSchemes),
		"\t\t</activity>",
		"\t</application>",
		"</manifest>",
	]);
}

// Godot's screen/immersive_mode: the system bars hidden, a swipe shows them for a moment; applied again
// whenever the window regains focus, because the system shows the bars after a dialog or a switch.
function immersiveMethods(target: Target): Vec<string> {
	if (!target.systemGestures.immersive) return [];
	return [
		"",
		"\t@Override",
		"\tpublic void onWindowFocusChanged(boolean hasFocus) {",
		"\t\tsuper.onWindowFocusChanged(hasFocus);",
		"\t\tif (hasFocus) immersive();",
		"\t}",
		"",
		"\t@SuppressWarnings(\"deprecation\")",
		"\tprivate void immersive() {",
		"\t\tif (android.os.Build.VERSION.SDK_INT >= 30) {",
		"\t\t\tandroid.view.WindowInsetsController bars = getWindow().getInsetsController();",
		"\t\t\tif (bars == null) return;",
		"\t\t\tbars.hide(android.view.WindowInsets.Type.systemBars());",
		"\t\t\tbars.setSystemBarsBehavior(android.view.WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);",
		"\t\t} else {",
		"\t\t\tgetWindow().getDecorView().setSystemUiVisibility(android.view.View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY",
		"\t\t\t\t| android.view.View.SYSTEM_UI_FLAG_FULLSCREEN | android.view.View.SYSTEM_UI_FLAG_HIDE_NAVIGATION",
		"\t\t\t\t| android.view.View.SYSTEM_UI_FLAG_LAYOUT_STABLE | android.view.View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN",
		"\t\t\t\t| android.view.View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION);",
		"\t\t}",
		"\t}",
	];
}

function mainActivity(target: Target): string {
	return lines([
		"package " + bootstrapPackage + ";",
		"",
		"import android.app.Activity;",
		"import android.content.Intent;",
		"import android.os.Bundle;",
		"import android.view.ViewGroup;",
		"import android.widget.FrameLayout;",
		"",
		"public final class MainActivity extends Activity {",
		"\t@Override",
		"\tprotected void onCreate(Bundle state) {",
		"\t\tsuper.onCreate(state);",
		"\t\tNativeApp.assets(getAssets(), getApplicationInfo().dataDir);",
		"\t\tFrameLayout root = new FrameLayout(this);",
		"\t\troot.setFocusable(true);",
		"\t\troot.setFocusableInTouchMode(true);",
		"\t\troot.setDescendantFocusability(ViewGroup.FOCUS_BEFORE_DESCENDANTS);",
		"\t\tsetContentView(root);",
		"\t\tNativeApp.start(root);",
		"\t\troot.addOnLayoutChangeListener((view, left, top, right, bottom, oldLeft, oldTop, oldRight, oldBottom) -> {",
		"\t\t\tif (right - left != oldRight - oldLeft || bottom - top != oldBottom - oldTop) {",
		"\t\t\t\tNativeApp.resize(right - left, bottom - top);",
		"\t\t\t}",
		"\t\t});",
		"\t}",
		"",
		"\t@Override",
		"\tprotected void onNewIntent(Intent intent) {",
		"\t\tsuper.onNewIntent(intent);",
		"\t\tNativeApp.newIntent(intent);",
		"\t}",
		"",
		"\t@Override",
		"\tpublic void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {",
		"\t\tsuper.onRequestPermissionsResult(requestCode, permissions, grantResults);",
		"\t\tNativeApp.permissionsResult(requestCode, permissions, grantResults);",
		"\t}",
		"",
		"\t@Override",
		"\tprotected void onActivityResult(int requestCode, int resultCode, Intent data) {",
		"\t\tsuper.onActivityResult(requestCode, resultCode, data);",
		"\t\tNativeApp.activityResult(requestCode, resultCode, data);",
		"\t}",
		"",
		"\t@Override",
		"\tprotected void onResume() {",
		"\t\tsuper.onResume();",
		"\t\tNativeApp.resume();",
		"\t}",
		"",
		"\t@Override",
		"\tprotected void onPause() {",
		"\t\tNativeApp.pause();",
		"\t\tsuper.onPause();",
		"\t}",
		"",
		"\t@Override",
		"\tprotected void onDestroy() {",
		"\t\tNativeApp.destroy();",
		"\t\tsuper.onDestroy();",
		"\t}",
		...immersiveMethods(target),
		"}",
	]);
}

function nativeApp(): string {
	return lines([
		"package " + bootstrapPackage + ";",
		"",
		"import android.content.Intent;",
		"import android.content.res.AssetManager;",
		"import android.widget.FrameLayout;",
		"",
		"public final class NativeApp {",
		"\tstatic {",
		"\t\tSystem.loadLibrary(\"" + nativeLibrary + "\");",
		"\t}",
		"",
		"\tstatic native void start(FrameLayout root);",
		"\tstatic native void resize(int width, int height);",
		"\tstatic native void pause();",
		"\tstatic native void resume();",
		"\tstatic native void destroy();",
		"\tstatic native void newIntent(Intent intent);",
		"\tstatic native void permissionsResult(int requestCode, String[] permissions, int[] grantResults);",
		"\tstatic native void activityResult(int requestCode, int resultCode, Intent data);",
		"\tstatic native void assets(AssetManager assets, String dataDir);",
		"",
		"\tprivate NativeApp() {}",
		"}",
	]);
}

export function gradleProject(graph: Graph, root: string, compiler: string): Result<Vec<GeneratedFile>, string> {
	for (const target of graph.targets) {
		if (target.platform() == Platform.Android) continue;
		return Result.err("Android project cannot contain the " + platformName(target.platform()) + " target '" + target.name + "'");
	}
	if (graph.targets.length != 1) {
		let names: Vec<string> = [];
		for (const target of graph.targets) names.push(target.name);
		return Result.err(
			"Android project holds exactly one application target; got " + graph.targets.length.toString() + ": " + names.join(", "),
		);
	}
	const target = graph.targets[0];
	try validate(target);
	return Result.ok([
		{ path: "settings.gradle", content: settingsGradle(graph.name, compiler, root + "/" + target.entry, defineList(target)) },
		{ path: "build.gradle", content: rootGradle(target) },
		{ path: "gradle.properties", content: lines(["org.gradle.jvmargs=-Xmx2048m -Dfile.encoding=UTF-8"]) },
		{
			path: "gradle/wrapper/gradle-wrapper.properties",
			content: lines([
				"distributionBase=GRADLE_USER_HOME",
				"distributionPath=wrapper/dists",
				"distributionUrl=https\\://services.gradle.org/distributions/gradle-9.3.1-bin.zip",
				"distributionSha256Sum=b266d5ff6b90eada6dc3b20cb090e3731302e553a27c5d3e4df1f0d76beaff06",
				"networkTimeout=10000",
				"validateDistributionUrl=true",
				"zipStoreBase=GRADLE_USER_HOME",
				"zipStorePath=wrapper/dists",
			]),
		},
		{ path: "app/build.gradle", content: appGradle(target, graph.files, root, compiler) },
		{ path: "app/" + assetsSourceFile, content: assetsSource() },
		{ path: "app/proguard-rules.pro", content: lines(["-keep class " + bootstrapPackage + ".NativeApp { native <methods>; }"]) },
		{ path: "app/src/main/AndroidManifest.xml", content: manifest(target) },
		{
			path: resources + "values/strings.xml",
			content: lines(["<?xml version=\"1.0\" encoding=\"utf-8\"?>", "<resources>", "\t<string name=\"app_name\">" + stringResource(target.shownName()) + "</string>", "</resources>"]),
		},
		{ path: bootstrapPath + "MainActivity.java", content: mainActivity(target) },
		{ path: bootstrapPath + "NativeApp.java", content: nativeApp() },
		...iconResources(target),
	]);
}
