#!/bin/zsh
# Builds "Sony Control.app" (Apple Silicon + Intel, macOS 13+) into ./build,
# then copies it to ~/Applications and makes ./build/Sony-Control.zip for sharing.
set -e
cd "$(dirname "$0")"
APP="build/Sony Control.app"
rm -rf "$APP" && mkdir -p "$APP/Contents/MacOS"
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target $arch-apple-macos13.0 \
    -framework IOBluetooth -framework SwiftUI \
    Sources/*.swift -o build/SonyControl-$arch
done
lipo -create build/SonyControl-arm64 build/SonyControl-x86_64 -output "$APP/Contents/MacOS/SonyControl"
rm build/SonyControl-arm64 build/SonyControl-x86_64
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
rm -f build/Sony-Control.zip
ditto -c -k --norsrc --keepParent "$APP" build/Sony-Control.zip
mkdir -p "$HOME/Applications" && rm -rf "$HOME/Applications/Sony Control.app"
cp -R "$APP" "$HOME/Applications/"
echo "built $APP and build/Sony-Control.zip"
