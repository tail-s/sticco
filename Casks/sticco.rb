cask "sticco" do
  version "0.2.0"
  sha256 "5f89a3bd9c1d5bb56b40f636696f439594136eae4617776caf6ffb18369f7d75"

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
