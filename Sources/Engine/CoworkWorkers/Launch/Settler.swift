import CoworkRecords
import Foundation

/// The one gate every settlement goes through. The first ending wins; the
/// record is ended, then the output sealed, then the launch\'s files removed.
actor Settler {
  private let id: DispatchID
  private let records: any RecordStoring
  private let output: any OutputStoring
  private let files: any LaunchFileWriting
  /// Whoever else is holding waiters on this dispatch. Told LAST, so nothing
  /// this launch already promised is delayed by somebody else's actor.
  private let watching: (any SettlementWatching)?
  private var ending: Ending?
  private var waiters: [CheckedContinuation<Ending, Never>] = []

  init(
    id: DispatchID,
    records: any RecordStoring,
    output: any OutputStoring,
    files: any LaunchFileWriting,
    watching: (any SettlementWatching)? = nil,
  ) {
    self.id = id
    self.records = records
    self.output = output
    self.files = files
    self.watching = watching
  }

  var isSettled: Bool {
    ending != nil
  }

  func settle(_ proposed: Ending) async {
    guard ending == nil else { return }
    ending = proposed
    try? await records.end(id, with: proposed)
    try? await output.seal(id)
    files.removeAll(for: id)
    let waiting = waiters
    waiters = []
    for waiter in waiting {
      waiter.resume(returning: proposed)
    }
    await watching?.settled(id, with: proposed)
  }

  func settled() async -> Ending {
    if let ending {
      return ending
    }
    return await withCheckedContinuation { waiters.append($0) }
  }
}
