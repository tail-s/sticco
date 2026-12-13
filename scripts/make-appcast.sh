#!/usr/bin/env bash
# Writes build/appcast.xml, the feed Sparkle reads, for build/Sticco-<version>.dmg. Run it on the final DMG
# (after notarization: stapling changes the file, and the signature covers every byte).
# Usage: scripts/make-appcast.sh <version>
#   SPARKLE_PRIVATE_KEY=…  the private EdDSA key, base64 as `generate_keys -x` exports it
#                          (default: the key in this Mac's login keychain)
#   DOWNLOAD_URL=…         where the DMG will be (default: the GitHub release v<version>)
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?version}"
DMG="build/Sticco-$VERSION.dmg"
PLIST=build/Sticco.app/Contents/Info.plist
SIGN_UPDATE=.build/artifacts/sparkle/Sparkle/bin/sign_update
[[ -f "$DMG" ]] || { echo "Missing $DMG"; exit 1; }
[[ -x "$SIGN_UPDATE" ]] || { echo "Missing $SIGN_UPDATE (it comes with the Sparkle package: run swift build)"; exit 1; }

plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$PLIST"; }
[[ "$(plist CFBundleShortVersionString)" == "$VERSION" ]] || { echo "build/Sticco.app is not version $VERSION"; exit 1; }
URL="${DOWNLOAD_URL:-https://github.com/tail-s/sticco/releases/download/v$VERSION/Sticco-$VERSION.dmg}"

# → sparkle:edSignature="…" length="…"
if [[ -n "${SPARKLE_PRIVATE_KEY:-}" ]]; then
  SIGNATURE="$(printf '%s' "$SPARKLE_PRIVATE_KEY" | "$SIGN_UPDATE" --ed-key-file - "$DMG")"
else
  SIGNATURE="$("$SIGN_UPDATE" "$DMG")"
fi
[[ "$SIGNATURE" == *'sparkle:edSignature="'* ]] || { echo "sign_update gave no signature: $SIGNATURE"; exit 1; }

# This version's CHANGELOG section, shown in Sparkle's update window.
NOTES="$(awk -v v="$VERSION" '/^## \[/ { p = index($0, "[" v "]") > 0; next } /^\[[0-9]/ { p = 0 } p' CHANGELOG.md)"
NOTES="${NOTES//]]>/]]]]><![CDATA[>}"

cat > build/appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Sticco</title>
    <link>https://github.com/tail-s/sticco</link>
    <item>
      <title>Sticco $VERSION</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$(plist CFBundleVersion)</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$(plist LSMinimumSystemVersion)</sparkle:minimumSystemVersion>
      <sparkle:fullReleaseNotesLink>https://github.com/tail-s/sticco/blob/main/CHANGELOG.md</sparkle:fullReleaseNotesLink>
      <description sparkle:format="markdown"><![CDATA[
$NOTES
]]></description>
      <enclosure url="$URL" type="application/octet-stream" $SIGNATURE />
    </item>
  </channel>
</rss>
XML
xmllint --noout build/appcast.xml
echo "Wrote build/appcast.xml (Sticco $VERSION, build $(plist CFBundleVersion))"
