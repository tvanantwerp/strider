#!/bin/bash
# Builds Strider for Apple Silicon and Intel Macs and packs it into build/Strider.dmg.
#
# Usage: scripts/make-dmg.sh 1.2
#
# The version shows in Finder's Get Info and in the app's About box. The build number is the
# count of commits, so every release gets a higher one.
set -euo pipefail

version="${1:?Give a version number, like: scripts/make-dmg.sh 1.2}"
cd "$(dirname "$0")/.."

build_number="$(git rev-list --count HEAD)"
products="build/Release/Build/Products/Release"
staging="build/dmg"
dmg="build/Strider.dmg"

xcodegen generate

xcodebuild \
  -scheme Strider \
  -configuration Release \
  -derivedDataPath build/Release \
  -destination 'generic/platform=macOS' \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  MARKETING_VERSION="$version" \
  CURRENT_PROJECT_VERSION="$build_number" \
  build

# The DMG window shows the app next to a shortcut to Applications, so people drag one onto the other.
rm -rf "$staging" "$dmg"
mkdir -p "$staging"
cp -R "$products/Strider.app" "$staging/"
ln -s /Applications "$staging/Applications"

diskutil image create from --format UDZO --volumeName "Strider" "$staging" "$dmg"

echo "Made $dmg (version $version, build $build_number)"
