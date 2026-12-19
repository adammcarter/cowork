import Foundation
import Testing

/// The corpus of real files under `Fixtures/`, one case each.
///
/// `valid/` must read and validate with no refusal. `malformed/` must be
/// refused by the reader. `invalid/` must read, and validate to exactly the
/// refusal paths listed one per line in the `.refusals` file beside it, where a
/// blank line names a refusal about the file as a whole. `semantic/` passes the
/// shape check and is refused by the loader, to the paths beside it likewise.
enum Fixtures {
  struct File: CustomTestStringConvertible {
    let name: String
    let url: URL
    var testDescription: String {
      name
    }

    var text: String {
      get throws { try String(contentsOf: url, encoding: .utf8) }
    }
  }

  static let root = (Bundle.module.resourceURL ?? Bundle.module.bundleURL)
    .appendingPathComponent("Fixtures")

  static func files(in group: String) -> [File] {
    let directory = root.appendingPathComponent(group)
    let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    return names.filter { $0.hasSuffix(".toml") }.sorted().map {
      File(name: "\(group)/\($0)", url: directory.appendingPathComponent($0))
    }
  }

  static let valid = files(in: "valid")
  static let malformed = files(in: "malformed")
  static let invalid = files(in: "invalid")
  static let semantic = files(in: "semantic")

  /// The refusal paths an invalid fixture is expected to earn.
  static func expectedPaths(for file: File) throws -> Set<String> {
    let sidecar = file.url.deletingPathExtension().appendingPathExtension("refusals")
    var lines = try String(contentsOf: sidecar, encoding: .utf8)
      .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    if lines.last?.isEmpty == true {
      lines.removeLast()
    }
    return Set(lines)
  }
}
