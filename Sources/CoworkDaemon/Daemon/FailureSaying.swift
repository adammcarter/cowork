import CoworkContract
import CoworkFailures
import CoworkRecords

// @use-case:registry.cross-process.a-failure-crosses-as-a-word-and-an-id#say
/// Something in the daemon that answers a failure: its detail to the daemon's
/// own stderr, its word and id to the socket.
protocol FailureSaying: Sendable {
  /// Where the detail is written.
  var failures: any FailureReporting { get }
}

extension FailureSaying {
  /// The failure as the answer the socket carries, once its detail is written.
  func say(_ failure: any FailureNaming) async -> RegistryResult {
    await writeDown(failure)
    return .failed(failure.said)
  }

  /// The failure of an ask about one dispatch, said with that dispatch's id
  /// when it names none itself. An id the ask did not parse names nothing.
  func say(_ failure: any FailureNaming, about id: DispatchID?) async -> RegistryResult {
    await say(id.map { failure.about($0.value) } ?? failure)
  }

  /// The failure of an ask about one task, said with that task's id when it
  /// names none itself.
  func say(_ failure: any FailureNaming, about task: TaskID) async -> RegistryResult {
    await say(failure.about(task.value))
  }

  /// Writes the failure down when there is something to find later: a fault,
  /// or a failure with detail. A routine refusal with nothing more to say
  /// writes nothing, so a status read of a plain dispatch never grows the log.
  func writeDown(_ failure: any FailureNaming) async {
    guard failure.word.kind == .fault || failure.detail != nil else { return }
    await failures.report(failure)
  }
}

// @use-case:end registry.cross-process.a-failure-crosses-as-a-word-and-an-id#say
