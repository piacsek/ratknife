#!/usr/bin/env bash
# Print the Homebrew formula for a released version, fetching the asset hashes
# from the GitHub release. Usage: scripts/homebrew-formula.sh 0.1.0 > Formula/ratknife.rb
set -euo pipefail

version="${1:?version without the leading v}"
base="https://github.com/piacsek/ratknife/releases/download/v${version}"

sha() {
  curl -fsSL "${base}/ratknife-$1.tar.gz.sha256" | cut -d' ' -f1
}

arm_mac="$(sha aarch64-apple-darwin)"
intel_mac="$(sha x86_64-apple-darwin)"
linux="$(sha x86_64-unknown-linux-gnu)"

cat <<FORMULA
class Ratknife < Formula
  desc "Cut releases, not corners: one shared toolkit for every Rust TUI"
  homepage "https://github.com/piacsek/ratknife"
  license "MIT"

  on_macos do
    on_arm do
      url "${base}/ratknife-aarch64-apple-darwin.tar.gz"
      sha256 "${arm_mac}"
    end
    on_intel do
      url "${base}/ratknife-x86_64-apple-darwin.tar.gz"
      sha256 "${intel_mac}"
    end
  end

  on_linux do
    on_intel do
      url "${base}/ratknife-x86_64-unknown-linux-gnu.tar.gz"
      sha256 "${linux}"
    end
  end

  def install
    bin.install "ratknife"
  end

  test do
    assert_equal "ratknife #{version}\n", shell_output("#{bin}/ratknife --version")
    assert_match "usage: ratknife", shell_output("#{bin}/ratknife bogus 2>&1", 1)
  end
end
FORMULA
