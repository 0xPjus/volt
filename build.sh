#!/bin/bash
# Builds Volt.app into ./build. Needs Xcode (or its command line tools).
#
#   ./build.sh            build only
#   ./build.sh install    build, copy to /Applications and open it
set -euo pipefail
cd "$(dirname "$0")"

NAME="Volt"
APP="build/$NAME.app"
SDK="$(xcrun --sdk macosx --show-sdk-path)"

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# One binary for Apple silicon, one for Intel, then both in one file.
for arch in arm64 x86_64; do
  xcrun swiftc -O -swift-version 5 -parse-as-library \
    -sdk "$SDK" -target "$arch-apple-macos14.0" \
    -framework AppKit -framework IOKit -framework ServiceManagement \
    Sources/*.swift -o "build/$NAME-$arch"
done
xcrun lipo -create "build/$NAME-arm64" "build/$NAME-x86_64" -output "$APP/Contents/MacOS/$NAME"
rm -f "build/$NAME-arm64" "build/$NAME-x86_64"

cp Resources/Info.plist "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
iconutil -c icns Resources/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
xattr -cr "$APP"
# Signed for running locally: no Apple account needed.
codesign --force --sign - "$APP"
echo "Built $APP"

if [ "${1:-}" = "install" ]; then
  osascript -e "quit app \"$NAME\"" >/dev/null 2>&1 || true
  rm -rf "/Applications/$NAME.app"
  ditto "$APP" "/Applications/$NAME.app"
  open "/Applications/$NAME.app"
  echo "Installed in /Applications."
fi
