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
ditto -c -k --keepParent "$APP" "$PWD/build/svgoshnik-0.9.0-macOS-universal.zip"
echo "App: $APP"
echo "Archive: $PWD/build/svgoshnik-0.9.0-macOS-universal.zip"
