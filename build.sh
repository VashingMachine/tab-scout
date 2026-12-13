#!/bin/bash
set -euo pipefail
SOURCE_DIR="$(cd "$(dirname "$0")" && pwd)"
OUTPUT_DIR="${TAB_SCOUT_OUTPUT_DIR:-$(dirname "$SOURCE_DIR")}"
APP_DIR="$OUTPUT_DIR/Tab Scout.app"
WORK_DIR="${TAB_SCOUT_WORK_DIR:-$SOURCE_DIR/.build}/build"
# A release is built for both kinds of Mac: TAB_SCOUT_ARCHS="arm64 x86_64". Otherwise only for this one.
ARCHS="${TAB_SCOUT_ARCHS:-$(uname -m)}"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources" "$WORK_DIR"
# compile <program> <sources and linker options...>: one build per processor kind, joined into one file.
compile() {
    local output="$1" arch slice slices=()
    shift
    for arch in $ARCHS; do
        slice="$WORK_DIR/$(basename "$output")-$arch"
        /usr/bin/xcrun swiftc -swift-version 5 -O -target "$arch-apple-macosx13.0" \
            -module-cache-path "$WORK_DIR/ModuleCache" "$@" -o "$slice"
        slices+=("$slice")
    done
    if (( ${#slices[@]} == 1 )); then /bin/cp -f "${slices[0]}" "$output"; else /usr/bin/lipo -create "${slices[@]}" -output "$output"; fi
}
cp "$SOURCE_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
# Stamp the commit and build time so the app can show which build is installed.
BUILD_INFO="$(git -C "$SOURCE_DIR" describe --always --dirty 2>/dev/null || echo "unknown commit"), built $(date '+%Y-%m-%d %H:%M')"
/usr/bin/plutil -insert TabScoutBuild -string "$BUILD_INFO" "$APP_DIR/Contents/Info.plist"
# osascript saves a compiled script back to its file after each run, with that run's arguments in it. Inside
# the app that would break the signature's seal and leave the last tab's address on disk, so the scripts are
# read-only: osascript then runs them as before and only notes on stderr that it could not save.
/bin/rm -f "$APP_DIR/Contents/Resources/SafariBridge.scpt" "$APP_DIR/Contents/Resources/ChromeBridge.scpt"
/usr/bin/osacompile -o "$APP_DIR/Contents/Resources/SafariBridge.scpt" "$SOURCE_DIR/Resources/SafariBridge.applescript"
/usr/bin/osacompile -l JavaScript -o "$APP_DIR/Contents/Resources/ChromeBridge.scpt" "$SOURCE_DIR/Resources/ChromeBridge.js"
/bin/chmod 444 "$APP_DIR/Contents/Resources/SafariBridge.scpt" "$APP_DIR/Contents/Resources/ChromeBridge.scpt"
/usr/bin/xcrun swiftc "$SOURCE_DIR/Resources/MakeIcon.swift" -o "$WORK_DIR/MakeIcon"
"$WORK_DIR/MakeIcon" "$WORK_DIR/TabScout.iconset"
/usr/bin/iconutil -c icns "$WORK_DIR/TabScout.iconset" -o "$APP_DIR/Contents/Resources/TabScout.icns"
compile "$APP_DIR/Contents/MacOS/TabScout" \
    "$SOURCE_DIR"/Sources/*.swift -lsqlite3 -Xlinker -weak_framework -Xlinker FoundationModels
# The helper a browser starts for Tab Scout's extension, one program under a name per kind of browser, and the
# extensions themselves.
compile "$APP_DIR/Contents/MacOS/TabScoutChromeHost" \
    "$SOURCE_DIR/Sources/ChromeHost/main.swift" "$SOURCE_DIR/Sources/NativeMessaging.swift"
/bin/cp -f "$APP_DIR/Contents/MacOS/TabScoutChromeHost" "$APP_DIR/Contents/MacOS/TabScoutFirefoxHost"
/bin/rm -rf "$APP_DIR/Contents/Resources/ChromeExtension"
/bin/cp -R "$SOURCE_DIR/Resources/ChromeExtension" "$APP_DIR/Contents/Resources/ChromeExtension"
# Firefox adds only a package Mozilla has signed, which sign-firefox.sh fetches. The signed package is used while
# it still holds these very files; otherwise the extension is packaged unsigned, which Zen can be told to accept.
FIREFOX_DIR="$SOURCE_DIR/Resources/FirefoxExtension"
FIREFOX_SIGNED="$SOURCE_DIR/Resources/FirefoxExtension.signed.xpi"
FIREFOX_PACKAGE="$APP_DIR/Contents/Resources/FirefoxExtension.xpi"
signed_is_current() {
    local file
    [[ -f "$FIREFOX_SIGNED" ]] || return 1
    for file in manifest.json background.js; do
        /usr/bin/unzip -p "$FIREFOX_SIGNED" "$file" 2>/dev/null | /usr/bin/cmp -s - "$FIREFOX_DIR/$file" || return 1
    done
}
/bin/rm -f "$FIREFOX_PACKAGE"
if signed_is_current; then
    /bin/cp "$FIREFOX_SIGNED" "$FIREFOX_PACKAGE"
else
    [[ ! -f "$FIREFOX_SIGNED" ]] || echo "warning: FirefoxExtension.signed.xpi no longer matches Resources/FirefoxExtension; run sign-firefox.sh" >&2
    (cd "$FIREFOX_DIR" && /usr/bin/zip -q -X "$FIREFOX_PACKAGE" manifest.json background.js)
fi
# Zen gets the same extension with the piece that makes its folders, which runs inside Zen itself. Firefox turns
# away a whole extension that carries such a piece, and Mozilla signs none, so this package is always unsigned;
# Zen adds it once its xpinstall.signatures.required setting is off.
ZEN_DIR="$SOURCE_DIR/Resources/ZenExtension"
ZEN_PACKAGE="$APP_DIR/Contents/Resources/ZenExtension.xpi"
/bin/rm -f "$ZEN_PACKAGE"
/usr/bin/zip -q -X -j "$ZEN_PACKAGE" "$ZEN_DIR/manifest.json" "$FIREFOX_DIR/background.js" "$ZEN_DIR/folders.js" "$ZEN_DIR/folders.json"
# Interrupted codesign runs can leave a temporary executable that must not be sealed as a resource.
if [[ -f "$APP_DIR/Contents/MacOS/TabScout.cstemp" ]]; then
    mv "$APP_DIR/Contents/MacOS/TabScout.cstemp" "$WORK_DIR/TabScout-interrupted.cstemp"
fi
# Apple notarizes only code with the hardened runtime, and every build has it, so that the copy in daily use runs
# under the same rules as a released one. A release (TAB_SCOUT_TIMESTAMP=1) also takes Apple's timestamp, which
# needs the network.
SIGN=(/usr/bin/codesign --force --options runtime --sign "${TAB_SCOUT_SIGN_IDENTITY:--}")
[[ "${TAB_SCOUT_TIMESTAMP:-}" != 1 ]] || SIGN+=(--timestamp)
# Nested code is signed before the app that seals it.
"${SIGN[@]}" --identifier local.tabscout.chrome-host "$APP_DIR/Contents/MacOS/TabScoutChromeHost"
"${SIGN[@]}" --identifier local.tabscout.firefox-host "$APP_DIR/Contents/MacOS/TabScoutFirefoxHost"
"${SIGN[@]}" --identifier local.tabscout.app --entitlements "$SOURCE_DIR/Resources/Entitlements.plist" "$APP_DIR"
/usr/bin/codesign --verify --strict "$APP_DIR"
printf 'Built %s\n' "$APP_DIR"
