#!/bin/bash
# Builds Specto for iPhone and iPad, with the Apple Watch app it carries, for the simulator.
# No signing and no simulator runtime needed: this is the compile check that CI runs, since the
# mobile apps compile part of the Mac app's sources (ADR-0078).
#
#   Scripts/build-mobile.sh                # iPhone and iPad app, with the Watch app inside
#   Scripts/build-mobile.sh SpectoWatch    # the Watch app alone
#
# Extra arguments go to xcodebuild. The app lands in
# .build/xcode-mobile/Build/Products/Debug-iphonesimulator/Specto.app.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

SCHEME="SpectoMobile"
if [ "${1:-}" = "SpectoWatch" ] || [ "${1:-}" = "SpectoMobile" ]; then
  SCHEME="$1"
  shift
fi

case "$SCHEME" in
  SpectoWatch) DESTINATION="generic/platform=watchOS Simulator" ;;
  *) DESTINATION="generic/platform=iOS Simulator" ;;
esac

python3 Scripts/generate-mobile-project.py --check

xcodebuild \
  -project SpectoMobile.xcodeproj \
  -scheme "$SCHEME" \
  -configuration "${CONFIGURATION:-Debug}" \
  -destination "$DESTINATION" \
  -derivedDataPath .build/xcode-mobile \
  -quiet \
  CODE_SIGNING_ALLOWED=NO \
  ARCHS="$(uname -m)" \
  ONLY_ACTIVE_ARCH=YES \
  "$@" \
  build

echo "Built $SCHEME for $DESTINATION"
