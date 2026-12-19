import CoworkConfig
import CoworkContract
import CoworkRecords

extension Daemon {
  /// The fingerprinter both ends of a continuation are measured with.
  ///
  /// It has to be the same at the launch that ISSUED a handle and at the
  /// follow-up that sends it back, or every follow-up would read as a change
  /// nobody made. Both ends resolve credentials the way this session's workers
  /// do, and commit to them under the records root's own key — the same root
  /// `LauncherFactory` derives, so the two cannot drift apart.
  func fingerprinter(for hello: SessionHello) -> any BackendFingerprinting {
    backendFingerprinter(
      resolving: credentials(for: hello),
      committing: RecordsRootCommitment(root: records.workspaceRoot?.deletingLastPathComponent()),
    )
  }
}
