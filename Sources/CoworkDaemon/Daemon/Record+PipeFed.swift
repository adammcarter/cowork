import CoworkContract
import CoworkRecords

extension Record {
  // @use-case:daemon.inheritance.an-orphaned-attached-worker-is-stopped-at-once#pipe-fed
  /// Whether this worker's output was a pipe its daemon read, so it went with
  /// that daemon. Only an explicitly detached launch writes to kernel files a
  /// successor can still read; a default that resolved to detached is piped as
  /// an attached one is. A record that does not say how it was launched, or
  /// predates provenance, proves nothing and is not taken for piped.
  var isPipeFed: Bool {
    guard let facts = launchFacts else { return false }
    switch facts.workers {
    case "attached":
      return true
    case "detached":
      return facts.attachmentProvenance == .resolvedDefault
    default:
      return false
    }
  }

  // @use-case:end daemon.inheritance.an-orphaned-attached-worker-is-stopped-at-once#pipe-fed
}
