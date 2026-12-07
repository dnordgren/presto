# version and sha256 are rewritten by .github/workflows/release.yml when a v* tag is pushed.
# 0.0.0 is a placeholder until the first release asset exists.
cask "presto" do
  version "0.1.0"
  sha256 "4718b29e0e189e64687b954c23df7bbe2539e7e8d451c029f94c64c43eb997dd"

  url "https://github.com/dnordgren/presto/releases/download/v#{version}/Presto-#{version}-macos.zip",
      verified: "github.com/dnordgren/presto/"
  name "Presto"
  desc "Menu bar text expander"
  homepage "https://github.com/dnordgren/presto"

  depends_on macos: :sonoma

  app "Presto.app"

  zap trash: "~/.config/presto"

  caveats <<~EOS
    Presto is ad-hoc signed and is not notarized. If Gatekeeper blocks the
    app, right-click Presto in Finder and choose Open, or clear the quarantine
    attribute. Then grant Accessibility and Input Monitoring under
    System Settings → Privacy & Security. Each upgrade changes the ad-hoc
    signature, so macOS asks for those permissions again.
  EOS
end
