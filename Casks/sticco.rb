cask "sticco" do
  version "0.3.0"
  sha256 "834912f0c3cb68bfbbf8b13d5312eb83ee9d3fb93af4f7efd6d9569538a456c0"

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
