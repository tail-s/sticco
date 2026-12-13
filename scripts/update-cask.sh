#!/usr/bin/env bash
# Writes Casks/sticco.rb (the Homebrew cask in this repository's tap) for a released DMG.
# Usage: scripts/update-cask.sh <version> <path-to-dmg | sha256>
# Users install with:  brew tap tail-s/sticco https://github.com/tail-s/sticco && brew install --cask tail-s/sticco/sticco
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?version}"
SHA="${2:?dmg path or sha256}"
[[ -f "$SHA" ]] && SHA="$(shasum -a 256 "$SHA" | cut -d' ' -f1)"
[[ "$SHA" =~ ^[0-9a-f]{64}$ ]] || { echo "Not a sha256: $SHA"; exit 1; }

mkdir -p Casks
cat > Casks/sticco.rb <<CASK
cask "sticco" do
  version "$VERSION"
  sha256 "$SHA"

  url "https://github.com/tail-s/sticco/releases/download/v#{version}/Sticco-#{version}.dmg"
  name "Sticco"
  desc "Sticky notes for the desktop"
  homepage "https://github.com/tail-s/sticco"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :sonoma

  app "Sticco.app"

  zap trash: [
    "~/Library/Application Support/Sticco",
    "~/Library/Caches/io.github.tail-s.sticco",
    "~/Library/HTTPStorages/io.github.tail-s.sticco",
    "~/Library/Preferences/io.github.tail-s.sticco.plist",
    "~/Library/Saved Application State/io.github.tail-s.sticco.savedState",
  ]
end
CASK
echo "Wrote Casks/sticco.rb ($VERSION)"
