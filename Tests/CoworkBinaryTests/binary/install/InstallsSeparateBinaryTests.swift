import Foundation
import Testing
import TestSupport

/// The rename policy itself is run by bash under a temporary prefix in
/// scripts/tests/install-rename-journey.py; here is only what the installer
/// says it does.
@Suite("binary.install.installs-separate-binary")
struct InstallsSeparateBinaryTests {
  // @use-case:binary.install.installs-separate-binary#unit-tests.the-installer-declares-cowork-as-its-destination-and-renames
  @Test func `the installer declares cowork as its destination and renames`() throws {
    let text = try String(contentsOfFile: PackageRoot.script("install.sh"), encoding: .utf8)
    #expect(text.contains(#"mv -f "$tmp" "$bin/cowork""#))
    #expect(!text.contains(#"cp "$tmp" "$bin/cowork""#))
    #expect(text.contains(#"mv "$bin/cowork" "$bin/cowork-v1""#))
    #expect(text.contains(#"[ ! -e "$bin/cowork-v1" ]"#))
  }

  // @use-case:end binary.install.installs-separate-binary#unit-tests.the-installer-declares-cowork-as-its-destination-and-renames
}
