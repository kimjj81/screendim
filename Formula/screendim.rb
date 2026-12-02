class Screendim < Formula
  desc "Dim every display to zero with one hotkey; any key, click or unlock restores"
  homepage "https://github.com/kimjj81/screendim"
  url "https://github.com/kimjj81/screendim/archive/refs/tags/v0.2.0.tar.gz"
  sha256 "86844a13573a882e6cf739d6d663c629800c1729f451dd46e0c71c63338eced4"
  license "MIT"
  head "https://github.com/kimjj81/screendim.git", branch: "main"

  depends_on arch: :arm64
  depends_on :macos

  def install
    system "make"
    bin.install "screendim"
  end

  def caveats
    <<~EOS
      Run this once to start screendim at login and enable the hotkey (ctrl+opt+cmd+b):
        screendim install
    EOS
  end

  test do
    assert_match "Usage:", shell_output("#{bin}/screendim help")
  end
end
