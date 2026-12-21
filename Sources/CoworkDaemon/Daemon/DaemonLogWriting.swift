import CoworkFailures

/// The daemon's own log: the file beside its socket that its stderr goes to.
/// One requirement, the line; what the daemon writes there is said below.
public protocol DaemonLogWriting: Sendable {
  /// Writes one whole line, without its newline.
  func write(line: String) async
}

extension DaemonLogWriting {
  // @use-case:daemon.departure.a-stop-is-written-in-the-daemons-own-log#line
  /// The one line a stop leaves, in the grammar every other line there uses,
  /// so the notice the sessions were given can be read without a wire log.
  func noteLeaving(because reason: String) async {
    await write(line: "cowork: notice daemon.leaving detail=" + FailureLine.bounded(reason))
  }

  // @use-case:end daemon.departure.a-stop-is-written-in-the-daemons-own-log#line

  // @use-case:daemon.inheritance.a-failed-look-at-the-records-is-tried-again#line
  /// The one line a run of failed looks at the records leaves. Its word is not
  /// `daemon.inherit_failed`, which is a daemon that would not serve.
  func noteRetrying(after error: any Error) async {
    await write(
      line: "cowork: error daemon.inherit_retrying detail=" + FailureLine.bounded("\(error)"),
    )
  }
  // @use-case:end daemon.inheritance.a-failed-look-at-the-records-is-tried-again#line
}
