/// WHICH BUILD SOMETHING IS, in the only terms that cannot be wrong.
///
/// Deliberately NOT a version string: every development build of a release
/// carries the same version, so a version comparison would let a freshly
/// installed binary attach to a daemon running the code it just replaced —
/// which is the failure the whole daemon exists to end.
public protocol BuildNaming: Sendable {
  /// What this build is called. A file that cannot be read names itself as
  /// unknown rather than as some other build: guessing here retires the wrong
  /// daemon.
  func build(of executable: String) -> String
}
