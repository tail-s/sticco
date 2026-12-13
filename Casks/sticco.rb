cask "sticco" do
  version "0.1.1"
  sha256 "4d49b17d933c678d5c4005b008c3dff11c83e3b68fbc3efe48608421270a6c72"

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
