import CoworkDaemon
import CoworkTransport

/// `BuildNaming` from a table: a test says what each path's build is called.
public struct MockNamedBuilds: BuildNaming {
  private let named: [String: String]
  private let otherwise: String

  public init(_ named: [String: String] = [:], otherwise: String = ExecutableDigest.unknown) {
    self.named = named
    self.otherwise = otherwise
  }

  public func build(of executable: String) -> String {
    named[executable] ?? otherwise
  }
}
