import Foundation
import Testing
import TestSupport

extension NoFailureDetailReachesTheClientTests {
  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.no-edge-module-describes-an-error
  @Test
  func `no edge module turns an error into text, by describing it or by interpolating it`(
  ) throws {
    let offences = try Self.edgeSources().flatMap { file in
      file.lines.enumerated().compactMap { index, line in
        Self.describes(line) ? "\(file.path):\(index + 1): \(line)" : nil
      }
    }

    #expect(offences.isEmpty, "\(offences.joined(separator: "\n"))")
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.no-edge-module-describes-an-error
}

private extension NoFailureDetailReachesTheClientTests {
  /// The modules whose words reach a client.
  static let edgeModules = ["CoworkTools", "CoworkToolKit", "CoworkMCP"]

  /// What turns a value into its whole text: a description asked for by name,
  /// or the value dropped bare into a string.
  static let describing = [
    "String(describing:",
    "String(reflecting:",
    ".localizedDescription",
    "\\(error)",
    "\\(failure)",
    "\\(fault)",
    "\\(refusal)",
  ]

  struct SourceFile {
    let path: String
    let lines: [Substring]
  }

  static func describes(_ line: Substring) -> Bool {
    describing.contains { line.contains($0) }
  }

  static func edgeSources() throws -> [SourceFile] {
    let sources = PackageRoot.url.appending(path: "Sources")
    return try edgeModules.flatMap { module in
      let root = sources.appending(path: module)
      let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
        .compactMap { $0 as? URL }
        .filter { $0.pathExtension == "swift" } ?? []
      #expect(!files.isEmpty, "no Swift files under \(module)")
      return try files.map { url in
        let text = try String(contentsOf: url, encoding: .utf8)
        let relative = url.path(percentEncoded: false)
          .replacingOccurrences(of: sources.path(percentEncoded: false), with: "")
        return SourceFile(
          path: relative,
          lines: text.split(separator: "\n", omittingEmptySubsequences: false),
        )
      }
    }
  }
}
