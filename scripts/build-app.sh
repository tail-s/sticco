#!/usr/bin/env bash
# Builds build/Sticco.app. Usage: scripts/build-app.sh [version]
#   UNIVERSAL=1           build arm64 + x86_64
#   SIGN_IDENTITY=…       "Developer ID Application: Name (TEAMID)" (default: ad-hoc signature)
#   BUILD_NUMBER=…        CFBundleVersion, which Sparkle compares (default: the number of commits)
#   SPARKLE_PUBLIC_KEY=…  key that updates must be signed with (default: Resources/sparkle-public-key.txt;
#                         without one, in-app updates are off and the update notice opens the release page)
#   SPARKLE_FEED_URL=…    update feed (default: appcast.xml of the latest GitHub release)
#   BUNDLE_ID=…           another bundle identifier, for a test copy that runs next to your own Sticco
#                         with its own settings (for example io.github.tail-s.sticco.dev)
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-0.1.0}"
BUILD="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
FEED="${SPARKLE_FEED_URL:-https://github.com/tail-s/sticco/releases/latest/download/appcast.xml}"
KEY="${SPARKLE_PUBLIC_KEY:-$(tr -d '[:space:]' < Resources/sparkle-public-key.txt 2>/dev/null || true)}"
ARCHS=(--arch arm64)
[[ "${UNIVERSAL:-0}" == "1" ]] && ARCHS=(--arch arm64 --arch x86_64)

swift build -c release "${ARCHS[@]}"
BIN_DIR="$(swift build -c release "${ARCHS[@]}" --show-bin-path)"

APP=build/Sticco.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN_DIR/Sticco" "$APP/Contents/MacOS/Sticco"
ditto "$BIN_DIR/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
sed -e "s|__VERSION__|$VERSION|" -e "s|__BUILD__|$BUILD|" -e "s|__SPARKLE_FEED__|$FEED|" -e "s|__SPARKLE_KEY__|$KEY|" \
  Resources/Info.plist > "$APP/Contents/Info.plist"
[[ -n "${BUNDLE_ID:-}" ]] && /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$APP/Contents/Info.plist"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
if compgen -G "Resources/Fonts/*.[ot]t[fc]" > /dev/null; then
  mkdir -p "$APP/Contents/Resources/Fonts"
  cp Resources/Fonts/*.[ot]t[fc] Resources/Fonts/*.txt "$APP/Contents/Resources/Fonts/" 2>/dev/null || true
fi

sign() {
  if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    # Developer ID: hardened runtime + secure timestamp, both required for notarization
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$@"
  else
    # Ad-hoc, local use only. No hardened runtime here: its library validation would refuse the ad-hoc signed
    # Sparkle.framework (no shared Team ID), and only notarization needs it.
    codesign --force --sign - "$@"
  fi
}
# Inside out, as Sparkle's documentation lists it: its helpers first, then the framework, then the app.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
sign "$SPARKLE/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$SPARKLE/XPCServices/Downloader.xpc"
sign "$SPARKLE/Autoupdate"
sign "$SPARKLE/Updater.app"
sign "$APP/Contents/Frameworks/Sparkle.framework"
sign "$APP"
echo "Built $APP ($VERSION, build $BUILD${KEY:+, in-app updates on})"
