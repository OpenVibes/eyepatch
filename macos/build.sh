#!/bin/bash
# Builds Eyepatch for the Mac.
#   ./build.sh          the whole app with its call camera and microphone: builds, installs in /Applications, starts it
#   ./build.sh app      the same, but keeps the build number, so macOS doesn't swap the call camera
#   ./build.sh build    builds only
#   ./build.sh dmg      the copy anyone can download: dist/Eyepatch-<version>.dmg, not tied to any team. macOS only loads a
#                       call camera from a signed build, so this one has the clean window and the microphone instead.
# Signing uses your own team from .team or EYEPATCH_TEAM. Never let Xcode pick one.
set -euo pipefail
cd "$(dirname "$0")"
command -v xcodegen >/dev/null || { echo "Install xcodegen first: brew install xcodegen"; exit 1; }
MODE="${1:-install}"; NAME=Eyepatch
export EYEPATCH_TEAM="${EYEPATCH_TEAM:-$(cat .team 2>/dev/null || true)}"

if [ "$MODE" = dmg ]; then
  export EYEPATCH_TEAM=
  ./audio-driver.sh build >/dev/null
  xcodegen generate --quiet
  xcodebuild -project $NAME.xcodeproj -scheme $NAME -configuration Release -derivedDataPath build/public -destination 'generic/platform=macOS' \
    CODE_SIGNING_ALLOWED=NO ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CURRENT_PROJECT_VERSION="$(date +%y%m%d%H%M)" -quiet build
  VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" build/public/Build/Products/Release/$NAME.app/Contents/Info.plist)
  STAGE=$(mktemp -d); APP="$STAGE/$NAME.app"
  ditto build/public/Build/Products/Release/$NAME.app "$APP"
  rm -rf "$APP/Contents/Library/SystemExtensions" "$APP/Contents/embedded.provisionprofile"
  xattr -cr "$APP"
  [ -d "$APP/Contents/Resources/EyepatchAudio.driver" ] && codesign --force -s - "$APP/Contents/Resources/EyepatchAudio.driver"
  codesign --force --options runtime --entitlements App/Public.entitlements -s - "$APP"
  codesign --verify --deep --strict "$APP"
  ln -s /Applications "$STAGE/Applications"
  mkdir -p dist; rm -f "dist/$NAME-$VERSION.dmg"
  hdiutil create -volname $NAME -srcfolder "$STAGE" -format UDZO -quiet "dist/$NAME-$VERSION.dmg"
  rm -rf "$STAGE"
  echo "Built macos/dist/$NAME-$VERSION.dmg"
  exit 0
fi

driver() {   # builds the microphone only when its sources changed
  local out=build/AudioDriver/Build/Products/Release/EyepatchAudio.driver
  [ -d "$out" ] && [ -z "$(find audio-driver.sh AudioDriver -newer "$out/Contents/MacOS/EyepatchAudio" -type f | head -1)" ] || ./audio-driver.sh build >/dev/null
}
[ -n "$EYEPATCH_TEAM" ] || { echo "Put your team ID in macos/.team or EYEPATCH_TEAM. Without a team, ./build.sh dmg makes a copy without the call camera."; exit 1; }
BUILD=$(date +%y%m%d%H%M)
[ "$MODE" = app ] && [ -d /Applications/$NAME.app ] && BUILD=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" /Applications/$NAME.app/Contents/Info.plist)
driver
xcodegen generate --quiet
xcodebuild -project $NAME.xcodeproj -scheme $NAME -configuration Release -derivedDataPath build -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$EYEPATCH_TEAM" CURRENT_PROJECT_VERSION="$BUILD" -quiet build
APP=build/Build/Products/Release/$NAME.app
echo "Built macos/$APP ($BUILD)"
[ "$MODE" = build ] && exit 0
osascript -e "tell application \"$NAME\" to quit" >/dev/null 2>&1 || true
for _ in 1 2 3 4 5 6; do pgrep -x $NAME >/dev/null || break; sleep 1; done
rm -rf "/Applications/$NAME.app"
ditto "$APP" "/Applications/$NAME.app"
open "/Applications/$NAME.app"
echo "Installed /Applications/$NAME.app"
