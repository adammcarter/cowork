import CoworkRecords
import CoworkTransport
import Foundation

/// The age-then-quota pass, supplying record evidence to both low-level output
/// sweeps.
///
/// It runs where WORK HAPPENS and never on a timer: once when a daemon starts,
/// because a machine back after a fortnight off has a root full of expired
/// transcripts and no seal coming, and again after every output seal, because a
/// root that is being used should not have to wait for the next startup. A
/// timer instead would be a sweep firing beside somebody's live launches.
struct OutputRetention {
  let records: any RecordStoring
  let output: any OutputStoring

  func sweep(before cutoff: Date) async {
    guard let all = try? await records.list() else { return }
    let eligible = Set(all.filter {
      !$0.id.isLegacy && $0.ending != nil && $0.completion?.processObserved == true
        && $0.completion?.notes.isEmpty == true && $0.settlementFault == nil
    }.map(\.id))
    _ = try? await output.sweepExpired(before: cutoff, eligible: eligible)
    _ = try? await output.sweepSealed(eligible: eligible)
    await sweepHomes(before: cutoff)
  }
}
