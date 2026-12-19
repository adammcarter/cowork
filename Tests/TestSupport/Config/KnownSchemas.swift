import CoworkConfig

/// The schemas a build knows, by version.
public struct KnownSchemas: SchemaResolving {
  /// Every version this cowork ships. A new version is one entry here.
  public static let shipped = KnownSchemas([SchemaV1()])

  private let byVersion: [Int: any SchemaDescribing]

  public init(_ schemas: [any SchemaDescribing]) {
    byVersion = Dictionary(uniqueKeysWithValues: schemas.map { ($0.version, $0) })
  }

  public var versions: [Int] {
    byVersion.keys.sorted()
  }

  public func schema(for version: Int) -> (any SchemaDescribing)? {
    byVersion[version]
  }
}
