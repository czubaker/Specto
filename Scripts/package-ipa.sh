#!/bin/bash
# Builds Specto for a real iPhone or iPad, with the Apple Watch app it carries, in the Release
# configuration and without signing, and packs it as an .ipa: the file a release carries.
#
#   Scripts/package-ipa.sh             # .build/ipa/Specto-<version>.ipa
#   Scripts/package-ipa.sh -jobs 4     # extra arguments go to xcodebuild
#
# The .ipa is not signed, so no device opens it as it is. Whoever installs it signs it with their
# own Apple account, with a sideloading tool or with Xcode (docs/mobile.md). Nothing of this Mac's
# signing goes into it: the team in Config/Local.xcconfig is left out of the build.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

VERSION="$(sed -nE 's/^MARKETING_VERSION[[:space:]]*=[[:space:]]*([^[:space:]]+).*/\1/p' Config/Mobile.xcconfig)"
if [ -z "$VERSION" ]; then
  echo "No MARKETING_VERSION in Config/Mobile.xcconfig" >&2
  exit 1
fi

python3 Scripts/generate-mobile-project.py --check

DERIVED=".build/xcode-mobile-release"
xcodebuild \
  -project SpectoMobile.xcodeproj \
  -scheme SpectoMobile \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -derivedDataPath "$DERIVED" \
  -quiet \
  CODE_SIGNING_ALLOWED=NO \
  DEVELOPMENT_TEAM="" \
  "$@" \
  build

APP="$DERIVED/Build/Products/Release-iphoneos/Specto.app"
if [ ! -d "$APP" ]; then
  echo "The build left no app at $APP" >&2
  exit 1
fi

OUT=".build/ipa"
IPA="Specto-$VERSION.ipa"
rm -rf "$OUT/Payload" "$OUT/$IPA"
mkdir -p "$OUT/Payload"
# ditto keeps the symbolic links and permissions a bundle has.
ditto "$APP" "$OUT/Payload/Specto.app"
# An .ipa is a zip with the app in a folder named Payload.
(cd "$OUT" && zip -qry "$IPA" Payload)
rm -rf "$OUT/Payload"

echo "Packed $OUT/$IPA ($(du -h "$OUT/$IPA" | cut -f1 | tr -d ' '))"
