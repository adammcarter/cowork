import CoworkRecords
import Foundation

public struct BinaryPaths: Sendable, Equatable {
  public let configuration: String
  public let records: String
  public init(
    config: String?,
    records: String?,
    environment: [String: String],
    home: String,
    directory: String,
  ) throws {
    configuration = try Self.absolute(
      config ?? environment["COWORK_CONFIG"]
        ?? home + "/.cowork/config.toml",
      directory: directory,
    )
    self.records = try Self.absolute(
      records ?? environment["COWORK_RECORDS"]
        ?? home + "/.cowork/dispatches",
      directory: directory,
    )
  }

  public static func requireWritableRecords(_ path: String) throws {
    do { try LegacyRecordRoot(root: URL(filePath: path)).requireNative() } catch {
      throw BinaryFailure(
        message: "cowork: \(error)",
        status: 74,
      )
    }
  }

  private static func absolute(_ path: String, directory: String) throws -> String {
    guard !path.isEmpty, !path.utf8.contains(0) else {
      throw BinaryFailure(message: "cowork: empty or invalid path", status: 78)
    }
    return URL(filePath: path, relativeTo: URL(filePath: directory, directoryHint: .isDirectory))
      .standardizedFileURL.path
  }
}
