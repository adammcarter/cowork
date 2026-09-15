import Foundation
import Testing
import TestSupport
@testable import CoworkConfig

/// The templates in `examples/` are what a new user copies into their own
/// `~/.cowork/config.toml`. A template the loader refuses breaks someone on
/// their first command, so every one of them is loaded here by the real loader
/// rather than read over by eye.
@Suite("config.document.every_shipped_template_loads")
struct EveryShippedTemplateLoadsTests {
  /// Every `.toml` in `examples/`, so a template added later is covered without
  /// anyone remembering to list it.
  static let templates: [String] = {
    let directory = PackageRoot.url.appending(path: "examples")
    let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    return names.filter { $0.hasSuffix(".toml") }.sorted()
  }()

  @Test func `the examples directory holds templates to check`() {
    #expect(!Self.templates.isEmpty, "examples/ must hold at least one template")
  }

  @Test(arguments: templates)
  func `a shipped template loads with no refusal`(name: String) throws {
    let text = try String(
      contentsOf: PackageRoot.url.appending(path: "examples").appending(path: name),
      encoding: .utf8,
    )
    let document = try TOMLDocumentReader().read(text)
    let outcome = CompatibleLoader().load(document)
    guard case let .loaded(configuration) = outcome else {
      guard case let .refused(refusals) = outcome else {
        Issue.record("\(name) neither loaded nor refused")
        return
      }
      Issue.record("\(name) was refused: \(refusals.map(\.message).joined(separator: "; "))")
      return
    }
    #expect(!configuration.clis.isEmpty, "\(name) must declare at least one cli row")
  }

  @Test(arguments: templates)
  func `a shipped template carries no personal path or private address`(name: String) throws {
    let text = try String(
      contentsOf: PackageRoot.url.appending(path: "examples").appending(path: name),
      encoding: .utf8,
    )
    for forbidden in ["/Users/", "192.168.", "10.0.", "172.16."] {
      #expect(!text.contains(forbidden), "\(name) holds \(forbidden)")
    }
  }
}
