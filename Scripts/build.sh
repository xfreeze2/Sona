#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

export MACOSX_DEPLOYMENT_TARGET=12.0
app="$PWD/build/Sona.app"
bin="$app/Contents/MacOS/Sona"

swift build -c debug --product Sona
"$(swift build -c debug --show-bin-path)/Sona" --iconset "$PWD/.build/Sona.iconset"

build_slice() {
    swift build -c release --product Sona --scratch-path ".build/$2" --triple "$1-apple-macosx12.0"
}
build_slice arm64 silicon &
arm=$!
build_slice x86_64 intel &
intel=$!
wait "$arm"
wait "$intel"

mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
iconutil -c icns .build/Sona.iconset -o "$app/Contents/Resources/Sona.icns"
# A running preview can still have its executable mapped. Replace it in one
# rename instead of writing the new slices into its mapped file.
xcrun lipo -create .build/silicon/arm64-apple-macosx/release/Sona \
    .build/intel/x86_64-apple-macosx/release/Sona -output .build/Sona-universal
xcrun lipo .build/Sona-universal -verify_arch arm64 x86_64
mv .build/Sona-universal "$bin"
plutil -lint "$app/Contents/Info.plist" Resources/Sona.entitlements
codesign --force --options runtime --timestamp=none --entitlements Resources/Sona.entitlements --sign - "$app"
codesign --verify --strict --verbose=2 "$app"
xcrun lipo "$bin" -archs
xcrun vtool -show-build "$bin"
echo "Local ad-hoc build: $app"
