#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${VERSION:?missing VERSION}" "${CODE:?missing CODE}"
build="$PWD/app-macos/build"
project=(-project app-macos/GltuSchedule.xcodeproj -scheme GltuSchedule -derivedDataPath "$build")
xcodebuild "${project[@]}" -destination 'platform=macOS' test
xcodebuild "${project[@]}" -configuration Release -destination 'generic/platform=macOS' ONLY_ACTIVE_ARCH=NO ARCHS='arm64 x86_64' CODE_SIGN_IDENTITY=- \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$CODE" build
app="$build/Build/Products/Release/GltuSchedule.app"
codesign --verify --deep --strict "$app"
for bundle in "$app" "$app/Contents/PlugIns/ScheduleWidgets.appex"; do
  plist="$bundle/Contents/Info.plist"
  test "$(plutil -extract CFBundleShortVersionString raw "$plist")" = "$VERSION"
  test "$(plutil -extract CFBundleVersion raw "$plist")" = "$CODE"
  executable=$(plutil -extract CFBundleExecutable raw "$plist")
  lipo "$bundle/Contents/MacOS/$executable" -verify_arch arm64 x86_64
done

mkdir -p dist
dmg="dist/GltuSchedule-$VERSION-macOS-universal.dmg"
dmgbuild -s .github/dmg-settings.py -D app="$app" "GltuSchedule $VERSION" "$dmg"
hdiutil verify "$dmg"
mount=$(mktemp -d)
trap 'hdiutil detach "$mount" >/dev/null || true; rmdir "$mount"' EXIT
hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$dmg"
test "$(readlink "$mount/Applications")" = /Applications
test -f "$mount/.DS_Store"
codesign --verify --deep --strict "$mount/GltuSchedule.app"
