# Homebrew cask for Starfall. `version` and `sha256` are those of a published
# DMG on https://github.com/jinquell/Starfall/releases (scripts/ci/fill_cask.py).
cask "starfall" do
  version "0.3.3"
  sha256 "4ec49b04c18197fd13e6912046912c3cf3ba48313008ac1085d7d81d4efff15a"

  url "https://github.com/jinquell/Starfall/releases/download/#{version}/Starfall-#{version}-arm64.dmg"
  name "Starfall"
  desc "Voice and text assistant that works your apps with an AI plan you already have"
  homepage "https://github.com/jinquell/Starfall"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "Starfall.app"

  uninstall quit: "local.starfall.desktop"

  # ~/.freefall, ~/.config/freefall and the Freefall folders in ~/Library are
  # shared with Freefall when both are installed, so they are not removed here.
  zap trash: "~/Library/Preferences/local.starfall.desktop.plist"

  caveats <<~EOS
    Starfall is not notarized. The first time you open it, macOS blocks it:
    open System Settings > Privacy & Security and click Open Anyway.
  EOS
end
