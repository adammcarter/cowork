/// Why a process could not be started at all.
public enum SpawnFailure: Error, Equatable, Sendable {
  case noSuchExecutable(String)
  /// The image is not an absolute pathname, so the working directory — which
  /// the CALLER chooses — would decide which program runs. Distinct from a
  /// missing program: this one is a configuration fault, not an installation.
  case imageNotAbsolute(String)
  case noSuchDirectory(String)
  /// The system's own words, when it is something else.
  case failed(String)
}
