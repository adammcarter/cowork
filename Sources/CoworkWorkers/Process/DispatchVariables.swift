/// The environment variables that name one dispatch's worker, and the way to
/// leave them behind.
///
/// Everything a worker starts inherits them, which is how the survivor survey
/// finds what it left. A process that is not the worker's, though one of its
/// own started it, must therefore be started without them.
public enum DispatchVariables {
  /// The file a worker declares its turns in.
  static let turnPath = "COWORK_TURN_PATH"
  /// The token each of those declarations carries.
  static let declareToken = "COWORK_DECLARE_TOKEN"

  // @use-case:binary.connection.a-started-daemon-carries-no-workers-own-variables#left-behind
  /// `environment` with nothing in it that names a worker.
  public static func removed(from environment: [String: String]) -> [String: String] {
    let names = [SystemProcessDiscovery.markVariable, turnPath, declareToken]
    return environment.filter { !names.contains($0.key) }
  }
  // @use-case:end binary.connection.a-started-daemon-carries-no-workers-own-variables#left-behind
}
