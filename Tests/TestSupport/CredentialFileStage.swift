import CoworkConfig
import Foundation

/// A configuration directory with a config file and, when asked, a `.env`
/// beside it at a chosen mode, for the credential-file suites.
public struct CredentialFileStage: Sendable {
  public let root: TemporaryRoot
  public let configurationPath: String
  public let envPath: String

  public init() throws {
    root = try TemporaryRoot()
    configurationPath = root.url.appendingPathComponent("config.toml").path
    try Data("schema = 1\n".utf8).write(to: URL(fileURLWithPath: configurationPath))
    envPath = root.url.appendingPathComponent(".env").path
  }

  /// Writes the credential file with these bytes at this mode.
  @discardableResult
  public func env(_ text: String, mode: Int = 0o600) throws -> CredentialFile {
    try env(Data(text.utf8), mode: mode)
  }

  @discardableResult
  public func env(_ data: Data, mode: Int = 0o600) throws -> CredentialFile {
    try data.write(to: URL(fileURLWithPath: envPath))
    try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: envPath)
    return file
  }

  public var file: CredentialFile {
    CredentialFile(besides: configurationPath)
  }

  public func reference(_ name: String) -> CredentialReference {
    CredentialReference(variable: name)
  }
}
