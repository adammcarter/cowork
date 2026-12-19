import CoworkContract
import CoworkRecords

extension RecordStoring {
  /// Each denial a stream reported becomes a conversation message of kind
  /// denied. An observation, not a settlement fact: a journal that will not
  /// take it, because the record has already ended, changes nothing about how
  /// the dispatch settles.
  func publish(_ denials: [StreamDenial], for id: DispatchID) async {
    for denial in denials {
      _ = try? await converse(
        id,
        .denied(tool: denial.tool, reason: denial.reason),
      )
    }
  }
}
