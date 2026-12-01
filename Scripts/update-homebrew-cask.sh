#!/usr/bin/env bash
# Points Specto's Homebrew cask (czubaker/homebrew-tap) at a published release.
#
# Usage: Scripts/update-homebrew-cask.sh VERSION
#
# Run it after `gh release create` and the appcast update (docs/releasing.md).
# The cask gets the SHA-256 of the DMG attached to the GitHub release, which is
# what Homebrew downloads; when .build/release/Specto-VERSION.dmg is still here,
# it has to match. Pre-releases (a version with a "-") stay out of the cask.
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
trap 'rm -rf "$WORK"' EXIT
gh repo clone "$TAP_REPO" "$WORK/tap" -- --quiet --depth 1
CASK="$WORK/tap/$CASK_PATH"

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
