import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation

/// The age rule joining the moment a dispatch's output is sealed.
///
/// A seal is when the root is already being claimed, measured and written, so
/// it is the natural moment for the age and the byte ceiling to be applied —
/// and it means the age a person configures takes effect while they are using
/// the machine rather than at the next startup. The cutoff is asked for afresh
/// each time, so a reloaded `ttl_seconds` is the one that is honoured.
struct SealRetention: OutputSealObserving {
  let records: any RecordStoring
  let output: any OutputStoring
  let cutoff: @Sendable () async -> Date

  func sealed(_: DispatchID) async {
    await OutputRetention(records: records, output: output).sweep(before: cutoff())
  }
}
