#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]]; then
  echo "This build requires macOS and Xcode." >&2; exit 1
fi
command -v xcodebuild >/dev/null || { echo "Install Xcode first."; exit 1; }
mkdir -p build
xcodebuild -project SVGoshnik.xcodeproj -scheme svgoshnik -configuration Release \
  -derivedDataPath "$PWD/build/DerivedData" -destination 'generic/platform=macOS' \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO build
APP="$PWD/build/DerivedData/Build/Products/Release/svgoshnik.app"
test -f "$APP/Contents/MacOS/svgoshnik"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
# Bundle the app and installation notice in one downloadable archive.
# Stage in a temporary directory, verify the signature again after copying,
# and replace the old ZIP only after the new archive passes integrity checks.
PACKAGE=$(mktemp -d "$PWD/build/Package.XXXXXX")
trap 'rm -rf "$PACKAGE"' EXIT
mkdir "$PACKAGE/payload"
/usr/bin/ditto "$APP" "$PACKAGE/payload/svgoshnik.app"
cp "$PWD/BEFORE-INSTALLING.txt" "$PACKAGE/payload/BEFORE-INSTALLING.txt"
/usr/bin/codesign --verify --deep --strict "$PACKAGE/payload/svgoshnik.app"
/usr/bin/ditto -c -k --sequesterRsrc "$PACKAGE/payload" "$PACKAGE/svgoshnik-0.9.2-macOS-universal.zip"
/usr/bin/unzip -tq "$PACKAGE/svgoshnik-0.9.2-macOS-universal.zip"
mv "$PACKAGE/svgoshnik-0.9.2-macOS-universal.zip" "$PWD/build/svgoshnik-0.9.2-macOS-universal.zip"
echo "App: $APP"
echo "Archive: $PWD/build/svgoshnik-0.9.2-macOS-universal.zip"
