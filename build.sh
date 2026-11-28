#!/bin/zsh
# Builds build/SkyWidget.app (Apple silicon + Intel) and build/SkyWidget.zip (the release asset).
# Needs only the Xcode Command Line Tools: xcode-select --install
set -euo pipefail
cd "${0:A:h}"

APP=build/SkyWidget.app
rm -rf build
mkdir -p "$APP/Contents/MacOS"

for arch in arm64 x86_64; do
    swiftc -swift-version 5 -O -target "$arch-apple-macos26.0" Sources/*.swift -o "build/SkyWidget-$arch"
done
lipo -create build/SkyWidget-arm64 build/SkyWidget-x86_64 -output "$APP/Contents/MacOS/SkyWidget"
rm build/SkyWidget-arm64 build/SkyWidget-x86_64
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
ditto -c -k --keepParent "$APP" build/SkyWidget.zip

echo "Built: $PWD/$APP"
