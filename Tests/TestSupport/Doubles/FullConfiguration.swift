import CoworkConfig
import Foundation

/// The sanitized complete configuration stays the single source for backend row shapes.
public enum FullConfiguration {
  public static func load() throws -> any ConfigurationDescribing {
    let url = URL(
      filePath: PackageRoot.testFile("CoworkConfigTests/Fixtures/a-full-configuration.toml"),
    )
    let document = try TOMLDocumentReader().read(String(contentsOf: url, encoding: .utf8))
    guard case let .loaded(configuration) = CompatibleLoader().load(document) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return configuration
  }
}
