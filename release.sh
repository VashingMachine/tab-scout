#!/bin/bash
# Builds Tab Scout for other people's Macs: for both kinds of processor, signed with a Developer ID certificate,
# in a disk image that Apple has notarized, so that it opens without a Gatekeeper warning.
#
#   bash release.sh             build, sign, notarize and check; leaves .build/release/Tab-Scout-<version>.dmg
#   bash release.sh --publish   the same, then create the GitHub release v<version> with the disk image
#   bash release.sh --rehearse  what can be tried without Apple: signs with any certificate there is, or none,
#                               and skips notarization. The result is not for handing out.
#
# The version is CFBundleShortVersionString in Resources/Info.plist; raise it, and CFBundleVersion, before a release.
# RELEASE_NOTES=notes.md gives the release its text; otherwise GitHub lists the changes since the last release.
#
# Needed once on this Mac:
#   1. A "Developer ID Application" certificate: Xcode > Settings > Accounts > the team > Manage Certificates > +.
#   2. A sign-in for Apple's notary service, saved in the keychain under the name tab-scout:
#        xcrun notarytool store-credentials tab-scout
#      It asks for the Apple ID, an app-specific password made at https://account.apple.com, and the team ID.
#      TAB_SCOUT_NOTARY_PROFILE names another saved sign-in.
set -euo pipefail
SOURCE_DIR="$(cd "$(dirname "$0")" && pwd)"
RELEASE_DIR="$SOURCE_DIR/.build/release"
PROFILE="${TAB_SCOUT_NOTARY_PROFILE:-tab-scout}"
MODE="build"
case "${1:-}" in
    "") ;;
    --publish) MODE="publish" ;;
    --rehearse) MODE="rehearse" ;;
    *) printf 'usage: bash release.sh [--publish | --rehearse]\n' >&2; exit 2 ;;
esac

fail() { printf 'release: %s\n' "$1" >&2; exit 1; }
step() { printf '\n== %s\n' "$1"; }

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$SOURCE_DIR/Resources/Info.plist")"
TAG="v$VERSION"
APP="$RELEASE_DIR/app/Tab Scout.app"
DMG="$RELEASE_DIR/Tab-Scout-$VERSION.dmg"

IDENTITIES="$(/usr/bin/security find-identity -v -p codesigning 2>/dev/null || true)"
IDENTITY="${TAB_SCOUT_SIGN_IDENTITY:-$(/usr/bin/awk '/"Developer ID Application: / { print $2; exit }' <<<"$IDENTITIES")}"
if [[ "$MODE" == rehearse ]]; then
    [[ -n "$IDENTITY" ]] || IDENTITY="$(/usr/bin/awk '/"Apple Development: / { print $2; exit }' <<<"$IDENTITIES")"
    [[ -n "$IDENTITY" ]] || IDENTITY="-"
else
    [[ -n "$IDENTITY" ]] || fail "no Developer ID Application certificate in the keychain; see the top of this script"
    /usr/bin/xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 \
        || fail "no working notary sign-in named \"$PROFILE\"; see the top of this script"
fi

# A release is of a commit GitHub has, so that the tag names the source the app was built from.
if [[ "$MODE" == publish ]]; then
    command -v gh >/dev/null || fail "the GitHub CLI (gh) is needed to publish"
    [[ -z "$(git -C "$SOURCE_DIR" status --porcelain)" ]] || fail "commit or stash your changes first"
    git -C "$SOURCE_DIR" fetch --quiet origin
    COMMIT="$(git -C "$SOURCE_DIR" rev-parse HEAD)"
    [[ -n "$(git -C "$SOURCE_DIR" branch -r --contains "$COMMIT")" ]] || fail "push this commit first"
    ! git -C "$SOURCE_DIR" ls-remote --exit-code --tags origin "refs/tags/$TAG" >/dev/null 2>&1 \
        || fail "$TAG is released already; raise the version in Resources/Info.plist"
    [[ -z "${RELEASE_NOTES:-}" || -f "$RELEASE_NOTES" ]] || fail "no such file: $RELEASE_NOTES"
fi

step "Building Tab Scout $VERSION for Apple silicon and Intel"
/bin/rm -rf "$RELEASE_DIR"
/bin/mkdir -p "$RELEASE_DIR"
TIMESTAMP=1
[[ "$IDENTITY" != "-" ]] || TIMESTAMP=0
TAB_SCOUT_OUTPUT_DIR="$(dirname "$APP")" TAB_SCOUT_ARCHS="arm64 x86_64" TAB_SCOUT_SIGN_IDENTITY="$IDENTITY" \
    TAB_SCOUT_TIMESTAMP="$TIMESTAMP" bash "$SOURCE_DIR/build.sh"
/usr/bin/codesign --verify --deep --strict "$APP"
for program in TabScout TabScoutChromeHost TabScoutFirefoxHost; do
    archs="$(/usr/bin/lipo -archs "$APP/Contents/MacOS/$program")"
    [[ "$archs" == *arm64* && "$archs" == *x86_64* ]] || fail "$program is built for \"$archs\" only"
    # Read whole before it is searched: a search that stops at its first match would end the other program early.
    signature="$(/usr/bin/codesign -dv "$APP/Contents/MacOS/$program" 2>&1)"
    [[ "$signature" =~ flags=[^[:space:]]*runtime ]] || fail "$program lacks the hardened runtime"
done
packaged="$(/usr/bin/unzip -l "$APP/Contents/Resources/FirefoxExtension.xpi")"
[[ "$packaged" == *META-INF/* ]] \
    || echo "note: the Firefox extension is not signed by Mozilla, so Firefox keeps it only until it quits (sign-firefox.sh)"

# notarize <file>: Apple scans it and records it as checked; its findings are printed when it turns the file down.
notarize() {
    local result id status
    result="$(/usr/bin/xcrun notarytool submit "$1" --keychain-profile "$PROFILE" --wait --output-format json)" || true
    id="$(/usr/bin/plutil -extract id raw - <<<"$result" 2>/dev/null || true)"
    status="$(/usr/bin/plutil -extract status raw - <<<"$result" 2>/dev/null || true)"
    if [[ "$status" != Accepted ]]; then
        [[ -z "$id" ]] || /usr/bin/xcrun notarytool log "$id" --keychain-profile "$PROFILE" >&2 || true
        fail "Apple did not notarize $(basename "$1"): ${status:-no answer} ${result}"
    fi
}

# The app carries its own proof of notarization, so that it opens on a Mac that is offline, and however it left
# the disk image.
if [[ "$MODE" != rehearse ]]; then
    step "Notarizing the app (a few minutes)"
    /usr/bin/ditto -c -k --keepParent "$APP" "$RELEASE_DIR/app.zip"
    notarize "$RELEASE_DIR/app.zip"
    /bin/rm -f "$RELEASE_DIR/app.zip"
    /usr/bin/xcrun stapler staple "$APP"
fi

step "Making the disk image"
STAGE="$RELEASE_DIR/image"
/bin/mkdir -p "$STAGE"
/usr/bin/ditto "$APP" "$STAGE/Tab Scout.app"
/bin/ln -s /Applications "$STAGE/Applications"
/usr/bin/hdiutil create -quiet -volname "Tab Scout $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"
/bin/rm -rf "$STAGE"
if [[ "$IDENTITY" != "-" ]]; then
    SIGN_IMAGE=(/usr/bin/codesign --force --sign "$IDENTITY")
    [[ "$TIMESTAMP" != 1 ]] || SIGN_IMAGE+=(--timestamp)
    "${SIGN_IMAGE[@]}" "$DMG"
fi

if [[ "$MODE" == rehearse ]]; then
    printf '\nRehearsed: %s\nIt is not notarized; do not hand it out.\n' "$DMG"
    exit 0
fi

step "Notarizing the disk image (a few minutes)"
notarize "$DMG"
/usr/bin/xcrun stapler staple "$DMG"

step "Checking it as Gatekeeper will"
/usr/bin/xcrun stapler validate "$DMG"
/usr/sbin/spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
MOUNT="$RELEASE_DIR/mount"
/usr/bin/hdiutil attach -quiet -nobrowse -readonly -mountpoint "$MOUNT" "$DMG"
trap '/usr/bin/hdiutil detach -quiet "$MOUNT" 2>/dev/null || true' EXIT
/usr/bin/xcrun stapler validate "$MOUNT/Tab Scout.app"
/usr/sbin/spctl --assess --type execute --verbose=2 "$MOUNT/Tab Scout.app"
/usr/bin/hdiutil detach -quiet "$MOUNT"
trap - EXIT
printf '\nReady: %s\nSHA-256: %s\n' "$DMG" "$(/usr/bin/shasum -a 256 "$DMG" | /usr/bin/awk '{ print $1 }')"

if [[ "$MODE" == publish ]]; then
    step "Publishing $TAG on GitHub"
    NOTES=(--generate-notes)
    [[ -z "${RELEASE_NOTES:-}" ]] || NOTES=(--notes-file "$RELEASE_NOTES")
    (cd "$SOURCE_DIR" && gh release create "$TAG" "$DMG" --target "$COMMIT" --title "Tab Scout $VERSION" "${NOTES[@]}")
fi
