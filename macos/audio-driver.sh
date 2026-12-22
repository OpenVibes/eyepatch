#!/bin/bash
# The Eyepatch Microphone: a renamed build of BlackHole (GPL-3.0, AudioDriver/BlackHole/LICENSE).
# It adds two audio devices to the Mac:
#   "Eyepatch Microphone"  input only, what call apps pick as their microphone
#   "Eyepatch Feed"        output only and hidden; Eyepatch plays the microphone you patched in into it
# Whatever goes into Eyepatch Feed comes out of Eyepatch Microphone.
#
#   ./audio-driver.sh build            build build/AudioDriver/EyepatchAudio.driver (no admin needed)
#   sudo ./audio-driver.sh install     build if needed, copy to /Library/Audio/Plug-Ins/HAL, restart Core Audio
#   sudo ./audio-driver.sh uninstall   remove it and restart Core Audio
# Restarting Core Audio cuts every app's sound for a second or two.
set -euo pipefail
cd "$(dirname "$0")"
OUT=build/AudioDriver
DRIVER=$OUT/Build/Products/Release/EyepatchAudio.driver
DEST=/Library/Audio/Plug-Ins/HAL/EyepatchAudio.driver
BUNDLE_ID=com.openvibes.eyepatch.audio

build() {
  TEAM="${EYEPATCH_TEAM-$(cat .team 2>/dev/null || true)}"
  # Without a team the driver is signed for this Mac only (ad hoc).
  if [ -n "$TEAM" ]; then SIGN=(DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development"); else SIGN=(DEVELOPMENT_TEAM= CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=-); fi
  xcodebuild -project AudioDriver/BlackHole/BlackHole.xcodeproj -target BlackHole -configuration Release \
    SYMROOT="$PWD/$OUT/Build/Products" OBJROOT="$PWD/$OUT/Build/Intermediates" \
    PRODUCT_NAME=EyepatchAudio PRODUCT_BUNDLE_IDENTIFIER=$BUNDLE_ID \
    "${SIGN[@]}" \
    MACOSX_DEPLOYMENT_TARGET=14.0 ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
    GCC_PREPROCESSOR_DEFINITIONS='$GCC_PREPROCESSOR_DEFINITIONS
      kDriver_Name=\"Eyepatch\"
      kPlugIn_BundleID=\"'$BUNDLE_ID'\"
      kPlugIn_Icon=\"BlackHole.icns\"
      kHas_Driver_Name_Format=false
      kDevice_Name=\"Eyepatch\ Microphone\"
      kDevice_IsHidden=false
      kDevice_HasInput=true
      kDevice_HasOutput=false
      kDevice2_Name=\"Eyepatch\ Feed\"
      kDevice2_IsHidden=true
      kDevice2_HasInput=false
      kDevice2_HasOutput=true
      kManufacturer_Name=\"OpenVibes\"
      kNumber_Of_Channels=1
      kSampleRates=48000
      kCanBeDefaultSystemDevice=false' \
    -quiet build
  codesign --verify --strict "$DRIVER"
  echo "Built $DRIVER"
}

restart_core_audio() {
  # launchd starts it again at once; apps lose sound for a moment.
  killall coreaudiod 2>/dev/null || true
  sleep 2
}

case "${1:-build}" in
  build) build ;;
  install)
    [ "$(id -u)" = 0 ] || { echo "Run with sudo: sudo $0 install"; exit 1; }
    if [ ! -d "$DRIVER" ]; then echo "Build it first (without sudo): $0 build"; exit 1; fi
    rm -rf "$DEST"
    ditto "$DRIVER" "$DEST"
    chown -R root:wheel "$DEST"
    restart_core_audio
    system_profiler SPAudioDataType 2>/dev/null | grep -q "Eyepatch Microphone" && echo "Installed: Eyepatch Microphone is ready." \
      || echo "Copied to $DEST, but Eyepatch Microphone isn't listed yet. Restart the Mac if it doesn't appear."
    ;;
  uninstall)
    [ "$(id -u)" = 0 ] || { echo "Run with sudo: sudo $0 uninstall"; exit 1; }
    rm -rf "$DEST"
    restart_core_audio
    echo "Removed the Eyepatch Microphone."
    ;;
  *) echo "usage: $0 build | sudo $0 install | sudo $0 uninstall"; exit 1 ;;
esac
