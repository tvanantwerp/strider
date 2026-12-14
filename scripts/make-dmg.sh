#!/bin/bash
# Builds Strider for Apple Silicon and Intel Macs and packs it into build/Strider.dmg.
#
# Usage: scripts/make-dmg.sh 1.2
#
# The version shows in Finder's Get Info, the app's About box and Settings. The build number is the
# count of commits, so every release gets a higher one, which is how the updater tells which version is newer.
#
# Set SIGNING_IDENTITY to the name of the release certificate (see scripts/set-up-release-keys.sh) to sign
# with it, and SIGNING_KEYCHAIN to the keychain holding it if that isn't your usual one. Only a copy signed this way
# looks for new versions. Without SIGNING_IDENTITY, the app keeps Xcode's ad hoc signature and never offers to
# replace itself with a release.
set -euo pipefail

version="${1:?Give a version number, like: scripts/make-dmg.sh 1.2}"
cd "$(dirname "$0")/.."

build_number="$(git rev-list --count HEAD)"
products="build/Release/Build/Products/Release"
staging="build/dmg"
dmg="build/Strider.dmg"
# Only signed release copies know where to look for new versions. GitHub's "latest" link always points at the newest release.
feed_url=""
if [[ -n "${SIGNING_IDENTITY:-}" ]]; then
  feed_url="https://github.com/tvanantwerp/strider/releases/latest/download/appcast.xml"
fi

if grep -q UPDATE_PUBLIC_KEY_GOES_HERE App/Info.plist; then
  echo "App/Info.plist has no update key yet. Run scripts/set-up-release-keys.sh first." >&2
  exit 1
fi

xcodegen generate

xcodebuild \
  -project Strider.xcodeproj \
  -scheme Strider \
  -configuration Release \
  -derivedDataPath build/Release \
  -destination 'generic/platform=macOS' \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  MARKETING_VERSION="$version" \
  CURRENT_PROJECT_VERSION="$build_number" \
  UPDATE_FEED_URL="$feed_url" \
  build

# Signing every release with the same certificate lets macOS see each version as the same app,
# so permissions like Bluetooth carry over after an update.
if [[ -n "${SIGNING_IDENTITY:-}" ]]; then
  codesign --force --deep --sign "$SIGNING_IDENTITY" ${SIGNING_KEYCHAIN:+--keychain "$SIGNING_KEYCHAIN"} "$products/Strider.app"
  codesign --verify --deep --strict "$products/Strider.app"
else
  echo "SIGNING_IDENTITY isn't set, so this copy keeps its ad hoc signature and doesn't update itself." >&2
fi

# The DMG window shows the app next to a shortcut to Applications, so people drag one onto the other.
rm -rf "$staging" "$dmg"
mkdir -p "$staging"
cp -R "$products/Strider.app" "$staging/"
ln -s /Applications "$staging/Applications"

diskutil image create from --format UDZO --volumeName "Strider" "$staging" "$dmg"

echo "Made $dmg (version $version, build $build_number)"
