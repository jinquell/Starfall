# Homebrew cask for Starglint. `version` and `sha256` are those of a published
# DMG on https://github.com/jinquell/Starglint/releases (scripts/ci/fill_cask.py).
cask "starglint" do
  version "1.0.0"
  sha256 "ad2e7bfce2b4fb44b8cd1c4bf783785b9752ec2f53c16e24993aacc2a1f1230c"

  url "https://github.com/jinquell/Starglint/releases/download/#{version}/Starglint-#{version}-arm64.dmg"
  name "Starglint"
  desc "Voice and text assistant that works your apps with an AI plan you already have"
  homepage "https://github.com/jinquell/Starglint"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "Starglint.app"

  uninstall quit: "local.starfall.desktop"

  # Not ~/.freefall and Freefall's folders in ~/Library: versions before 0.5.0
  # kept their records there, and Freefall may use them.
  zap trash: [
    "~/.config/starglint",
    "~/.starglint",
    "~/Library/Application Support/Starglint",
    "~/Library/Logs/Starglint",
    "~/Library/Preferences/local.starfall.desktop.plist",
  ]

  caveats <<~EOS
    Starglint is not notarized. The first time you open it, macOS blocks it:
    open System Settings > Privacy & Security and click Open Anyway.
  EOS
end
