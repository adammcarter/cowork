import CoworkDaemon
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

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

  // @use-case:binary.install.installs-separate-binary#unit-tests.a-differing-predecessor-is-kept-as-cowork-v1-a-same-version-is-replaced
  @Test func `a differing predecessor is kept as cowork-v1, a same version is replaced`()
    throws
  {
    let prefix = try Self.prefix()
    defer { try? FileManager.default.removeItem(atPath: prefix) }
    let bin = prefix + "/bin"
    try FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
    try Self.fakeBinary(at: bin + "/cowork", version: "0.1.0")
    try Self.installStep(prefix: prefix, version: "0.2.0")
    #expect(try String(contentsOfFile: bin + "/cowork-v1", encoding: .utf8).contains("0.1.0"))
    #expect(Self.version(bin + "/cowork") == "0.2.0")
    try Self.installStep(prefix: prefix, version: "0.2.0")
    #expect(try String(contentsOfFile: bin + "/cowork-v1", encoding: .utf8).contains("0.1.0"))
    #expect(Self.version(bin + "/cowork") == "0.2.0")
  }
  // @use-case:end binary.install.installs-separate-binary#unit-tests.a-differing-predecessor-is-kept-as-cowork-v1-a-same-version-is-replaced
}

private extension InstallsSeparateBinaryTests {
  static func prefix() throws -> String {
    let path = NSTemporaryDirectory() + "cowork-install-" + UUID().uuidString
    try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    return path
  }

  static func fakeBinary(at path: String, version: String) throws {
    try "#!/bin/sh\necho \(version)\n".write(toFile: path, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
  }

  static func version(_ path: String) -> String? {
    let process = Process()
    process.executableURL = URL(filePath: path)
    let pipe = Pipe()
    process.standardOutput = pipe
    try? process.run()
    process.waitUntilExit()
    return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// The installer's final step alone — the rename policy — run against a fake
  /// built binary, so the policy is proven without a release build.
  static func installStep(prefix: String, version: String) throws {
    let bin = prefix + "/bin"
    let tmp = bin + "/.cowork.incoming"
    try fakeBinary(at: tmp, version: version)
    let text = try String(contentsOfFile: PackageRoot.script("install.sh"), encoding: .utf8)
    let start = try #require(text.range(of: "version=\"$(\"$tmp\" --version)\""))
    let step = String(text[start.lowerBound...])
    let prelude = "set -euo pipefail\nsay() { :; }\ndie() { echo \"$*\" >&2; exit 1; }\n"
    let script = prelude + "bin=\"\(bin)\"\ntmp=\"\(tmp)\"\n" + step
    let process = Process()
    process.executableURL = URL(filePath: "/bin/bash")
    process.arguments = ["-c", script]
    process.standardOutput = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
  }
}
