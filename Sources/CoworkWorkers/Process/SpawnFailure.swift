/// Why a process could not be started at all.
public enum SpawnFailure: Error, Equatable, Sendable {
  case noSuchExecutable(String)
  /// The image is not an absolute pathname, so the working directory — which
  /// the CALLER chooses — would decide which program runs. Distinct from a
  /// missing program: this one is a configuration fault, not an installation.
  case imageNotAbsolute(String)
  case noSuchDirectory(String)
  /// A NUL byte in some part of the spec, which the system would cut short.
  /// Says nothing of where: the value could be a credential.
  case nulByte
  /// The system's own words, when it is something else.
  case failed(String)
}
