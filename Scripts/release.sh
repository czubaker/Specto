#!/usr/bin/env bash
# Builds Specto's release DMG (see docs/releasing.md).
#
# Specto has no Developer ID, so the app is ad-hoc signed and not notarized.
# Sparkle reads appcast.xml from czubaker/Specto's main branch once a day and
# accepts updates signed with Specto's EdDSA key (build-app.sh's defaults).
#
# Usage: Scripts/release.sh VERSION BUILD_NUMBER
#   e.g. Scripts/release.sh 1.0.0 1
# VERSION is a plain version such as 1.0.0 or 1.1.0-beta.1, without a "v"; the
# GitHub release's tag is the same string. BUILD_NUMBER must grow with every
# release, because Sparkle compares it.
# Writes .build/release/Specto-VERSION.dmg, prints its SHA-256 and the
# `gh release create` command that publishes it. Nothing is published here.

set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

REPO="czubaker/Specto"

if [[ $# -ne 2 ]]; then
  echo "Usage: Scripts/release.sh VERSION BUILD_NUMBER" >&2
  exit 1
fi
VERSION=$1
BUILD_NUMBER=$2
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$ ]]; then
  echo "ERROR: VERSION must look like 1.0.0 or 1.1.0-beta.1 (no \"v\" prefix), got: $VERSION" >&2
  exit 1
fi
if [[ ! "$BUILD_NUMBER" =~ ^[0-9]+$ ]]; then
  echo "ERROR: BUILD_NUMBER must be a whole number, got: $BUILD_NUMBER" >&2
  exit 1
fi

# build-app.sh reads the version from version.env; restore it afterwards.
VERSION_BACKUP=$(mktemp)
cp version.env "$VERSION_BACKUP"
trap 'cp "$VERSION_BACKUP" version.env; rm -f "$VERSION_BACKUP"' EXIT
printf 'MARKETING_VERSION=%s\nBUILD_NUMBER=%s\n' "$VERSION" "$BUILD_NUMBER" > version.env

SPECTO_SIGNING=adhoc \
ARCHES="arm64 x86_64" \
  Scripts/build-app.sh release

APP=".build/app/Specto.app"
Scripts/verify-release-app.sh "$APP"

ARCHS=$(lipo -archs "$APP/Contents/MacOS/Specto")
if [[ "$ARCHS" != *x86_64* || "$ARCHS" != *arm64* ]]; then
  echo "ERROR: not a universal binary (found: $ARCHS)" >&2
  exit 1
fi
# Every release must take updates: without the key Sparkle rejects them all,
# and without automatic checks people never hear of them.
if [[ -z "$(/usr/libexec/PlistBuddy -c "Print SUPublicEDKey" "$APP/Contents/Info.plist" 2>/dev/null)" ]]; then
  echo "ERROR: the app has no SUPublicEDKey, so it could not install any update" >&2
  exit 1
fi
if [[ "$(/usr/libexec/PlistBuddy -c "Print SUEnableAutomaticChecks" "$APP/Contents/Info.plist" 2>/dev/null)" != "true" ]]; then
  echo "ERROR: SUEnableAutomaticChecks isn't true; unset SPECTO_SPARKLE_AUTOMATIC_UPDATES for a release" >&2
  exit 1
fi
BUILT_VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
if [[ "$BUILT_VERSION" != "$VERSION" ]]; then
  echo "ERROR: built version $BUILT_VERSION, expected $VERSION" >&2
  exit 1
fi

OUT=".build/release"
STAGING="$OUT/dmg"
DMG="$OUT/Specto-$VERSION.dmg"
rm -rf "$STAGING" "$DMG"
mkdir -p "$STAGING"
ditto "$APP" "$STAGING/Specto.app"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "Specto" -srcfolder "$STAGING" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGING"

PRERELEASE_FLAG=""
if [[ "$VERSION" == *-* ]]; then
  PRERELEASE_FLAG=" --prerelease"
fi

echo "DMG: $DMG"
echo "Architectures: $ARCHS"
shasum -a 256 "$DMG"
echo ""
echo "To publish, push the commit, then run:"
echo "  gh release create $VERSION $DMG --repo $REPO --target $(git rev-parse HEAD) --title \"Specto $VERSION\"$PRERELEASE_FLAG --notes-file <notes.md>"
