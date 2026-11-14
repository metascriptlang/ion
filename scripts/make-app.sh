#!/usr/bin/env bash
# Wrap an ion-built binary into a macOS .app bundle.
#
# Usage:
#   make-app.sh <binary-path> <app-name> <bundle-id> [<output-dir>] [flags...]
#
# Flags:
#   --url-scheme=NAME    Register a URL scheme (e.g. --url-scheme=myapp).
#   --icon=PATH.icns     Bundle an app icon. If omitted, app uses default.
#   --asset=PATH         Copy a file into Contents/Resources/. Pass multiple
#                        times. Loaded by ion via NSBundle fallback.
#   --sign[=IDENTITY]    Code-sign the bundle. No value → ad-hoc sign (-).
#                        Pass a Developer ID for distribution.
#   --hardened           Add `--options runtime` to codesign (Hardened Runtime).
#                        Required for notarization. Implies --sign.
#                        WARNING: Hardened Runtime rejects loading dylibs signed
#                        by a different Team ID (e.g. Homebrew SDL3). Either:
#                          - bundle dylibs into Frameworks/ and re-sign, OR
#                          - add `com.apple.security.cs.disable-library-validation`
#                            via --entitlements (weaker, but works for dogfood).
#   --entitlements=PATH  Bundle a .entitlements plist; passed to codesign.
#                        Required for hardened apps that need exceptions
#                        (e.g. JIT, debugger, disable-library-validation).
#
# Distribution workflow (after this script):
#   1. Sign with --hardened --sign="Developer ID Application: ..."
#   2. zip -r app.zip Foo.app
#   3. xcrun notarytool submit app.zip --keychain-profile NOTARY --wait
#   4. xcrun stapler staple Foo.app
#
# Example (dogfood):
#   make-app.sh out/debug/main "MyApp" com.example.myapp out \
#     --url-scheme=myapp --icon=assets/icon.icns --sign
#
# Example (distribution):
#   make-app.sh out/debug/main "MyApp" com.example.myapp out \
#     --url-scheme=myapp --icon=assets/icon.icns \
#     --hardened --entitlements=assets/app.entitlements \
#     --sign="Developer ID Application: Your Company (TEAMID)"

set -euo pipefail

if [[ $# -lt 3 ]]; then
  echo "usage: $0 <binary-path> <app-name> <bundle-id> [<output-dir>] [flags...]" >&2
  exit 2
fi

BINARY="$1"
APP_NAME="$2"
BUNDLE_ID="$3"
# OUT_DIR is the optional 4th positional. Must not absorb a flag — `${4:-...}`
# alone would happily take "--url-scheme=…" as OUT_DIR and break downstream
# rm/cp paths. Guard explicitly.
if [[ $# -ge 4 && "${4}" != --* ]]; then
  OUT_DIR="$4"
else
  OUT_DIR="$(dirname "$BINARY")"
fi
URL_SCHEME=""
ICON_PATH=""
DO_SIGN=""
SIGN_IDENTITY="-"
ASSETS=()
HARDENED=""
ENTITLEMENTS_PATH=""

shift 3
# 4th arg is OUT_DIR if it doesn't start with --; otherwise it's a flag
if [[ $# -gt 0 && "$1" != --* ]]; then shift; fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --url-scheme=*) URL_SCHEME="${1#*=}" ;;
    --icon=*)       ICON_PATH="${1#*=}" ;;
    --sign)         DO_SIGN="1" ;;
    --sign=*)       DO_SIGN="1"; SIGN_IDENTITY="${1#*=}" ;;
    --asset=*)      ASSETS+=("${1#*=}") ;;
    --hardened)     HARDENED="1"; DO_SIGN="1" ;;
    --entitlements=*) ENTITLEMENTS_PATH="${1#*=}" ;;
    *) echo "warn: unknown flag $1" >&2 ;;
  esac
  shift
done

if [[ ! -x "$BINARY" ]]; then
  echo "error: binary not found or not executable: $BINARY" >&2
  exit 1
fi

APP_DIR="$OUT_DIR/$APP_NAME.app"
CONTENTS="$APP_DIR/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"
FRAMEWORKS="$CONTENTS/Frameworks"

rm -rf "$APP_DIR"
mkdir -p "$MACOS"

# Copy binary as the bundle's main executable.
EXEC_NAME="$(basename "$BINARY")"
cp "$BINARY" "$MACOS/$EXEC_NAME"
chmod +x "$MACOS/$EXEC_NAME"

# Bundle every dylib the binary loads from outside the OS (/usr/lib, /System) into Frameworks/,
# with the dylibs those load in turn, and point each reference at @rpath, which ion links as
# @executable_path/../Frameworks. An SDK may sit anywhere (SDL3_PREFIX in src/ipc.ms), so no
# prefix is trusted to exist on the user's Mac. A dependency missing here stops the build.
image_deps() {
  local id
  id=$(otool -D "$1" | tail -n +2)
  otool -L "$1" | tail -n +2 | awk '{print $1}' \
    | grep -v -E '^(/usr/lib/|/System/|@executable_path/|@loader_path/)' \
    | grep -v -x -F "${id:-@none}" || true
}

image_rpaths() {
  otool -l "$1" | awk '/LC_RPATH/{f=1} f && / path /{print $2; f=0}'
}

resolve_dep() {
  local dep=$1 image rpath
  shift
  if [[ "$dep" != @rpath/* ]]; then
    [[ -f "$dep" ]] && echo "$dep"
    return 0
  fi
  for image in "$@"; do
    for rpath in $(image_rpaths "$image" | grep -v '^@'); do
      [[ -f "$rpath/${dep#@rpath/}" ]] && { echo "$rpath/${dep#@rpath/}"; return 0; }
    done
  done
  return 0
}

bundle_deps() {
  local image=$1 dep name found
  while IFS= read -r dep; do
    [[ -z "$dep" ]] && continue
    name=$(basename "$dep")
    if [[ ! -f "$FRAMEWORKS/$name" ]]; then
      found=$(resolve_dep "$dep" "$image" "$MACOS/$EXEC_NAME")
      if [[ -z "$found" ]]; then
        echo "error: $(basename "$image") loads $dep, which is not on this Mac, so it cannot be bundled" >&2
        exit 1
      fi
      mkdir -p "$FRAMEWORKS"
      cp "$(readlink -f "$found")" "$FRAMEWORKS/$name"
      chmod u+w "$FRAMEWORKS/$name"
      install_name_tool -id "@rpath/$name" "$FRAMEWORKS/$name" 2>/dev/null
      echo "  bundled: $name ($found)"
      bundle_deps "$FRAMEWORKS/$name"
    fi
    [[ "$dep" == "@rpath/$name" ]] || install_name_tool -change "$dep" "@rpath/$name" "$image" 2>/dev/null
  done <<< "$(image_deps "$image")"
}

bundle_deps "$MACOS/$EXEC_NAME"
for IMAGE in "$MACOS/$EXEC_NAME" "$FRAMEWORKS"/*.dylib; do
  [[ -f "$IMAGE" ]] || continue
  for OLD_RPATH in $(image_rpaths "$IMAGE" | grep -v '^@'); do
    install_name_tool -delete_rpath "$OLD_RPATH" "$IMAGE" 2>/dev/null
    echo "  stripped rpath: $OLD_RPATH ($(basename "$IMAGE"))"
  done
done

# Bundle icon if provided.
ICON_ENTRY=""
if [[ -n "$ICON_PATH" ]]; then
  if [[ ! -f "$ICON_PATH" ]]; then
    echo "error: icon not found: $ICON_PATH" >&2; exit 1
  fi
  mkdir -p "$RESOURCES"
  cp "$ICON_PATH" "$RESOURCES/AppIcon.icns"
  ICON_ENTRY="
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>"
fi

# Bundle additional assets (images, fonts, html files) into Resources/.
if [[ ${#ASSETS[@]} -gt 0 ]]; then
  mkdir -p "$RESOURCES"
  for ASSET in "${ASSETS[@]}"; do
    if [[ ! -f "$ASSET" ]]; then
      echo "error: asset not found: $ASSET" >&2; exit 1
    fi
    cp "$ASSET" "$RESOURCES/$(basename "$ASSET")"
  done
fi

URL_TYPES_BLOCK=""
if [[ -n "$URL_SCHEME" ]]; then
  URL_TYPES_BLOCK="
    <key>CFBundleURLTypes</key>
    <array>
      <dict>
        <key>CFBundleURLName</key>
        <string>$BUNDLE_ID.url</string>
        <key>CFBundleURLSchemes</key>
        <array>
          <string>$URL_SCHEME</string>
        </array>
      </dict>
    </array>"
fi

cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key>
    <string>$EXEC_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleVersion</key>
    <string>0.0.1</string>
    <key>CFBundleShortVersionString</key>
    <string>0.0.1</string>
    <key>LSMinimumSystemVersion</key>
    <string>11.0</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>$APP_NAME needs the microphone to record audio.</string>
    <key>NSCameraUsageDescription</key>
    <string>$APP_NAME needs the camera to show video and take pictures.</string>
    <key>NSHighResolutionCapable</key>
    <true/>$ICON_ENTRY$URL_TYPES_BLOCK
</dict>
</plist>
PLIST

# Sign last (codesign verifies bundle integrity, so all files must be in place).
# Sign inside-out: bundled dylibs first, then the app bundle. Hardened Runtime
# rejects loading dylibs that aren't signed, so this order matters.
if [[ -n "$DO_SIGN" ]]; then
  CODESIGN_ARGS=(--force --sign "$SIGN_IDENTITY" --timestamp=none)
  if [[ -n "$HARDENED" ]]; then
    CODESIGN_ARGS+=(--options runtime)
  fi

  if [[ -d "$FRAMEWORKS" ]]; then
    for DYLIB in "$FRAMEWORKS"/*.dylib; do
      [[ -f "$DYLIB" ]] || continue
      codesign "${CODESIGN_ARGS[@]}" "$DYLIB" 2>&1
    done
  fi

  if [[ -n "$ENTITLEMENTS_PATH" ]]; then
    if [[ ! -f "$ENTITLEMENTS_PATH" ]]; then
      echo "error: entitlements not found: $ENTITLEMENTS_PATH" >&2; exit 1
    fi
    CODESIGN_ARGS+=(--entitlements "$ENTITLEMENTS_PATH")
  fi
  codesign "${CODESIGN_ARGS[@]}" "$APP_DIR" 2>&1
fi

echo "built: $APP_DIR"
