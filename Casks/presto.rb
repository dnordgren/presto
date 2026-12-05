# version and sha256 are rewritten by .github/workflows/release.yml when a v* tag is pushed.
# 0.0.0 is a placeholder until the first release asset exists.
cask "presto" do
  version "0.0.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/dnordgren/presto/releases/download/v#{version}/Presto-#{version}-macos.zip",
      verified: "github.com/dnordgren/presto/"
  name "Presto"
  desc "Menu bar text expander"
  homepage "https://github.com/dnordgren/presto"

  depends_on macos: ">= :sonoma"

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
