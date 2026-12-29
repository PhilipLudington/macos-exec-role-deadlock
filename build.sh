#!/bin/bash
# Builds build/ExecLauncher.app and build/FullScreenGame.app. Does not run them.
set -euo pipefail
cd "$(dirname "$0")"
rm -rf build
for name in ExecLauncher FullScreenGame; do
  app=build/$name.app
  mkdir -p "$app/Contents/MacOS"
  sed "s/@NAME@/$name/g" Info.plist.in > "$app/Contents/Info.plist"
  if [ $name = FullScreenGame ]; then
    plutil -insert LSApplicationCategoryType -string public.app-category.action-games "$app/Contents/Info.plist"
    plutil -insert LSSupportsGameMode -bool YES "$app/Contents/Info.plist"
  fi
  xcrun clang -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Werror -O2 -framework Cocoa main.m -o "$app/Contents/MacOS/$name"
  codesign --force --sign - "$app"
done
echo "built build/ExecLauncher.app and build/FullScreenGame.app"
