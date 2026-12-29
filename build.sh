#!/bin/bash
# Builds build/spinner and build/FullScreenGame.app. Does not run them.
set -euo pipefail
cd "$(dirname "$0")"
rm -rf build
app=build/FullScreenGame.app
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/Info.plist"
xcrun clang -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Werror -O2 -framework Cocoa game.m -o "$app/Contents/MacOS/FullScreenGame"
codesign --force --sign - "$app" 2>/dev/null
xcrun clang -Wall -Wextra -Werror -Wno-unused-result -O2 spinner.c -o build/spinner
echo "built build/spinner and build/FullScreenGame.app"
