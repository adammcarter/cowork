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
        // cowork's own root. The legacy tree's `dispatches` is readable history,
        // never a place this build writes.
        ?? home + "/.cowork/records",
      directory: directory,
    )
  }

  /// The records root a verb uses when none is said: environment, then home.
  /// Empty when the environment names an empty path, which the caller refuses,
  /// and outside the executable, where no path resolves to the user's home.
  public static func defaultRecords() -> String {
    guard BinaryHost.isLive else { return "" }
    return (try? BinaryPaths(
      config: nil,
      records: nil,
      environment: ProcessInfo.processInfo.environment,
      home: NSHomeDirectory(),
      directory: FileManager.default.currentDirectoryPath,
    ).records) ?? ""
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
    // @use-case:binary.paths.a-path-is-spelled-the-same-before-and-after-it-exists#lexical
    // By the words alone. `standardizedFileURL` also drops a leading /private,
    // but only once the path exists, so a session that worked out its records
    // root before the folder was made and a daemon started after it would name
    // one folder two ways, and the daemon would refuse the session.
    return URL(filePath: path, relativeTo: URL(filePath: directory, directoryHint: .isDirectory))
      .absoluteURL.standardized.path(percentEncoded: false)
    // @use-case:end binary.paths.a-path-is-spelled-the-same-before-and-after-it-exists#lexical
  }
}
