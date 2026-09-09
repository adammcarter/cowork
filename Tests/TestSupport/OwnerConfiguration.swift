import CoworkConfig
import Foundation

/// The sanitized owner fixture stays the single source for backend row shapes.
public enum OwnerConfiguration {
  public static func load() throws -> any ConfigurationDescribing {
    let url = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .appending(path: "CoworkConfigTests/Fixtures/owner-sanitized.toml")
    let document = try TOMLDocumentReader().read(String(contentsOf: url, encoding: .utf8))
    guard case let .loaded(configuration) = CompatibleLoader().load(document) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return configuration
  }
}
