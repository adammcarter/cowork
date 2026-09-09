import CoworkDaemon

//: @use-case:binary.install.installs_separate_binary
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.install.installs_separate_binary")
struct InstallsSeparateBinaryTests {
  @Test func installer() throws {
    let text = try String(contentsOfFile: "scripts/install.sh", encoding: .utf8)
    #expect(text.contains("$bin/cowork-next"))
    #expect(!text.contains(#"mv -f "$tmp" "$bin/cowork""#))
  }
}

//: @use-case:end binary.install.installs_separate_binary
