/// WHO THIS PROCESS IS, as the kernel and the shell know it.
///
/// The seam exists because the daemon has no way to observe any of this for a
/// session and must not try: its own pid, working directory and environment are
/// the DAEMON's, and a record stamped from them would say every dispatch on the
/// machine came from one place.
public protocol ProcessDescribing: Sendable {
  var processID: Int32 { get }
  var workingDirectory: String { get }
  /// WHOLE. It decides the lineage that separates one session's dispatches from
  /// another's and the `env:NAME` credentials a backend resolves; sending a
  /// chosen subset would mean deciding here which of a user's own variables
  /// their own worker is allowed to see, and getting that list wrong is silent.
  var environment: [String: String] { get }
  /// Where this process's binary is, resolved — from the kernel rather than
  /// from `argv[0]`. A daemon that has changed directory cannot resolve a
  /// relative `argv[0]` any more, and a build named from a path that no longer
  /// resolves matched no hello and retired the daemon on the first session to
  /// attach.
  var executablePath: String { get }
}
