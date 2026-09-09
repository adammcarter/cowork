import CoworkRecords
import CoworkTransport
import Foundation

/// The startup pass supplies record evidence to both low-level output sweeps.
struct StartupOutputRetention {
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
