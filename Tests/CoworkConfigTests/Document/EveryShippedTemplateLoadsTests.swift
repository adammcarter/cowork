import Foundation
import Testing
import TestSupport
@testable import CoworkConfig

/// Shipped templates are someone’s first configuration. Every one is loaded by
/// the real loader rather than read over by eye, so a refusal cannot ship.
@Suite("config.document.every_shipped_template_loads")
struct EveryShippedTemplateLoadsTests {
  @Test(arguments: Self.templateDirectories)
  func `each template directory holds files to check`(directory: String) {
    #expect(
      !Self.templates(in: directory).isEmpty,
      "\(directory)/ must hold at least one template",
    )
  }

  @Test(arguments: templates)
  func `a shipped configuration or fragment loads with no refusal`(path: String) throws {
    let text = try Self.documentText(at: path)
    let document = try TOMLDocumentReader().read(text)
    let outcome = CompatibleLoader().load(document)
    guard case let .loaded(configuration) = outcome else {
      guard case let .refused(refusals) = outcome else {
        Issue.record("\(path) neither loaded nor refused")
        return
      }
      Issue.record("\(path) was refused: \(refusals.map(\.message).joined(separator: "; "))")
      return
    }
    let declaresSomething = !configuration.clis.isEmpty
      || !configuration.providers.isEmpty
      || !configuration.servers.isEmpty
    #expect(declaresSomething, "\(path) must declare a CLI, provider, or MCP server")
  }

  @Test(arguments: templates)
  func `a shipped template carries no personal path or private address`(path: String) throws {
    let text = try Self.text(at: path)
    for forbidden in ["/Users/", "192.168.", "10.0.", "172.16."] {
      #expect(!text.contains(forbidden), "\(path) holds \(forbidden)")
    }
  }

  @Test(arguments: Self.templatePaths)
  func `each template begins with its boundary header`(path: String) throws {
    let header = try Self.text(at: path).split(separator: "\n", maxSplits: 3).prefix(3)
    #expect(header.count == 3, "\(path) must open with three boundary lines")
    #expect(header[0].hasPrefix("# WHAT:"), "\(path) must say what it contains")
    #expect(header[1].hasPrefix("# WHEN:"), "\(path) must say when to reach for it")
    #expect(header[2].hasPrefix("# WHERE:"), "\(path) must say where it goes")
  }

  @Test(arguments: Self.templatePaths)
  func `only the starter template is a whole configuration`(path: String) throws {
    let text = try Self.text(at: path)
    let declaresSchema = text.split(separator: "\n").contains("schema = 1")
    #expect(declaresSchema == (path == Self.wholeConfigurationTemplate))
  }
}

private extension EveryShippedTemplateLoadsTests {
  static let templateDirectories = ["examples", "templates"]
  static let wholeConfigurationTemplate = "templates/config.toml.template"

  static let templates = Self.templateDirectories
    .flatMap { directory in Self.templates(in: directory).map { "\(directory)/\($0)" } }
    .sorted()

  static let templatePaths = Self.templates.filter { $0.hasPrefix("templates/") }

  static func templates(in directory: String) -> [String] {
    let url = PackageRoot.url.appending(path: directory)
    let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
    return names.filter { $0.hasSuffix(".toml") || $0.hasSuffix(".toml.template") }.sorted()
  }

  static func text(at path: String) throws -> String {
    try String(contentsOf: PackageRoot.url.appending(path: path), encoding: .utf8)
  }

  static func documentText(at path: String) throws -> String {
    let text = try Self.text(at: path)
    guard path.hasPrefix("templates/"), path != Self.wholeConfigurationTemplate else { return text }
    return "schema = 1\n\n\(text)"
  }
}
