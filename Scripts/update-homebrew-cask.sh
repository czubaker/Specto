#!/usr/bin/env bash
# Points Specto's Homebrew cask (czubaker/homebrew-tap) at a published release.
#
# Usage: Scripts/update-homebrew-cask.sh VERSION
#
# Run it after `gh release create` and the appcast update (docs/releasing.md).
# The cask gets the SHA-256 of the DMG attached to the GitHub release, which is
# what Homebrew downloads. Before that, the DMG has to match the signature in
# Specto's update feed, which only Specto's private update key can make, so the
# cask never pins a DMG someone else attached to the release; and when
# .build/release/Specto-VERSION.dmg is still here, it has to match too.
#
# Pre-releases (a version with a "-") stay out of the cask. Moving the cask to
# an older version than it has needs ALLOW_DOWNGRADE=1.
set -euo pipefail

VERSION="${1:-}"
if [[ -z "$VERSION" ]]; then
  echo "Usage: $0 VERSION" >&2
  exit 64
fi
if [[ "$VERSION" == *-* ]]; then
  echo "Specto $VERSION is a pre-release; the Homebrew cask follows stable releases only." >&2
  exit 0
fi
if [[ ! "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]]; then
  echo "ERROR: '$VERSION' isn't a version like 1.2.0." >&2
  exit 64
fi

ROOT=$(cd "$(dirname "$0")/.." && pwd)
APP_REPO="czubaker/Specto"
TAP_REPO="czubaker/homebrew-tap"
CASK_PATH="Casks/specto.rb"
ASSET="Specto-${VERSION}.dmg"
SIGN_UPDATE="${SPECTO_SIGN_UPDATE:-$ROOT/.build/artifacts/sparkle/Sparkle/bin/sign_update}"
FEED_URL="https://raw.githubusercontent.com/$APP_REPO/main/appcast.xml"

if [[ ! -x "$SIGN_UPDATE" ]]; then
  echo "ERROR: $SIGN_UPDATE is needed to check the release against the update feed; run swift build first." >&2
  exit 1
fi

# sign_update verifies with the Keychain's key, so that key has to be the one
# every Specto install trusts: the public key pinned in build-app.sh.
GENERATE_KEYS="$(dirname "$SIGN_UPDATE")/generate_keys"
PINNED_KEY=$(sed -n -E 's/^SPARKLE_PUBLIC_ED_KEY=\$\{SPECTO_SPARKLE_PUBLIC_ED_KEY-([^}]*)\}$/\1/p' "$ROOT/Scripts/build-app.sh")
KEYCHAIN_KEY=$("$GENERATE_KEYS" --account specto -p 2>/dev/null || true)
if [[ -z "$PINNED_KEY" || "$KEYCHAIN_KEY" != "$PINNED_KEY" ]]; then
  echo "ERROR: the Keychain's Sparkle key (account specto) isn't the public key Specto ships with in build-app.sh." >&2
  exit 1
fi

# The published asset's digest is what Homebrew will check its download against.
if ! DIGEST=$(gh release view "$VERSION" --repo "$APP_REPO" --json assets \
  --jq ".assets[] | select(.name == \"$ASSET\") | .digest"); then
  echo "ERROR: couldn't read release $VERSION of $APP_REPO; publish it first." >&2
  exit 1
fi
if [[ "$DIGEST" != sha256:* ]]; then
  echo "ERROR: release $VERSION of $APP_REPO has no $ASSET with a SHA-256 digest." >&2
  exit 1
fi
SHA256="${DIGEST#sha256:}"
if [[ ! "$SHA256" =~ ^[0-9a-f]{64}$ ]]; then
  echo "ERROR: release $VERSION's $ASSET digest isn't a SHA-256: $DIGEST" >&2
  exit 1
fi

LOCAL_DMG="$ROOT/.build/release/$ASSET"
if [[ -f "$LOCAL_DMG" ]]; then
  LOCAL_SHA256=$(shasum -a 256 "$LOCAL_DMG" | cut -d ' ' -f 1)
  if [[ "$LOCAL_SHA256" != "$SHA256" ]]; then
    echo "ERROR: $LOCAL_DMG isn't the $ASSET published in release $VERSION." >&2
    exit 1
  fi
fi

WORK=$(mktemp -d)
MOUNT="$WORK/dmg"
cleanup() {
  if [[ -d "$MOUNT" ]]; then
    hdiutil detach "$MOUNT" -quiet 2>/dev/null || true
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT
gh repo clone "$TAP_REPO" "$WORK/tap" -- --quiet --depth 1
CASK="$WORK/tap/$CASK_PATH"

CURRENT=$(sed -n -E 's/^  version "([^"]*)"$/\1/p' "$CASK")
if [[ -n "$CURRENT" && "$CURRENT" != "$VERSION" ]]; then
  NEWER=$(printf '%s\n%s\n' "$CURRENT" "$VERSION" | sort -V | tail -n 1)
  if [[ "$NEWER" != "$VERSION" && "${ALLOW_DOWNGRADE:-}" != "1" ]]; then
    echo "ERROR: the cask installs Specto $CURRENT, newer than $VERSION. Run with ALLOW_DOWNGRADE=1 to roll it back." >&2
    exit 1
  fi
fi

# The DMG Homebrew will download, checked against the update feed's signature.
curl -fsSL -o "$WORK/$ASSET" "https://github.com/$APP_REPO/releases/download/$VERSION/$ASSET"
if [[ "$(shasum -a 256 "$WORK/$ASSET" | cut -d ' ' -f 1)" != "$SHA256" ]]; then
  echo "ERROR: the downloaded $ASSET doesn't match release $VERSION's digest." >&2
  exit 1
fi
# The feed's entry for this version: its signature, then its build number.
FEED_ENTRY=$(gh api "repos/$APP_REPO/contents/appcast.xml" --jq .content | base64 -D \
  | python3 -I -c '
import sys
import xml.etree.ElementTree as ET
SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
for enclosure in ET.parse(sys.stdin).getroot().iter("enclosure"):
    if enclosure.get(SPARKLE + "shortVersionString") == sys.argv[1]:
        print(enclosure.get(SPARKLE + "edSignature", ""), enclosure.get(SPARKLE + "version", ""))
        break
' "$VERSION")
FEED_SIGNATURE="${FEED_ENTRY%% *}"
FEED_BUILD="${FEED_ENTRY#* }"
if [[ -z "$FEED_SIGNATURE" ]]; then
  echo "ERROR: Specto $VERSION isn't in appcast.xml on main yet; list it there first (docs/releasing.md)." >&2
  exit 1
fi
if ! "$SIGN_UPDATE" --verify "$WORK/$ASSET" "$FEED_SIGNATURE" --account specto >/dev/null; then
  echo "ERROR: release $VERSION's $ASSET doesn't match the update feed's signature." >&2
  exit 1
fi

# The app inside has to be this version and trust the same key, or it would
# refuse every later update.
mkdir -p "$MOUNT"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$MOUNT" "$WORK/$ASSET" -quiet
APP_PLIST="$MOUNT/Specto.app/Contents/Info.plist"
APP_KEY=$(/usr/libexec/PlistBuddy -c "Print :SUPublicEDKey" "$APP_PLIST" 2>/dev/null || true)
APP_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_PLIST" 2>/dev/null || true)
APP_BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP_PLIST" 2>/dev/null || true)
APP_FEED=$(/usr/libexec/PlistBuddy -c "Print :SUFeedURL" "$APP_PLIST" 2>/dev/null || true)
hdiutil detach "$MOUNT" -quiet
if [[ "$APP_VERSION" != "$VERSION" ]]; then
  echo "ERROR: release $VERSION's $ASSET holds Specto ${APP_VERSION:-of no known version}, not $VERSION." >&2
  exit 1
fi
# Homebrew installs keep updating through Sparkle, so the app has to read the
# real feed and carry the build number the feed lists for this version.
if [[ "$APP_FEED" != "$FEED_URL" ]]; then
  echo "ERROR: Specto.app in release $VERSION reads its updates from ${APP_FEED:-nowhere}, not $FEED_URL." >&2
  exit 1
fi
if [[ -z "$FEED_BUILD" || "$APP_BUILD" != "$FEED_BUILD" ]]; then
  echo "ERROR: Specto.app in release $VERSION is build ${APP_BUILD:-?}, but the feed lists build ${FEED_BUILD:-?}." >&2
  exit 1
fi
if [[ "$APP_KEY" != "$PINNED_KEY" ]]; then
  echo "ERROR: Specto.app in release $VERSION's $ASSET doesn't trust the update key pinned in build-app.sh." >&2
  exit 1
fi

sed -i '' -E \
  -e "s/^  version \"[^\"]*\"$/  version \"$VERSION\"/" \
  -e "s/^  sha256 \"[^\"]*\"$/  sha256 \"$SHA256\"/" \
  "$CASK"
if ! grep -qx "  version \"$VERSION\"" "$CASK" || ! grep -qx "  sha256 \"$SHA256\"" "$CASK"; then
  echo "ERROR: couldn't set the version and sha256 in $TAP_REPO's $CASK_PATH." >&2
  exit 1
fi

if git -C "$WORK/tap" diff --quiet; then
  echo "$TAP_REPO's cask already installs Specto $VERSION."
  exit 0
fi
git -C "$WORK/tap" commit --quiet --all --message "specto $VERSION"
git -C "$WORK/tap" push --quiet origin HEAD
echo "$TAP_REPO's cask now installs Specto $VERSION (sha256 $SHA256)."
