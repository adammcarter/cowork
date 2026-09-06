import CoworkRecords
import Foundation

/// The one gate every settlement goes through. The first ending wins; the
/// record is ended, then the output sealed, then the launch\'s files removed.
actor Settler {
  private let id: DispatchID
  private let records: any RecordStoring
  private let output: any OutputStoring
  private let files: any LaunchFileWriting
  private var ending: Ending?
  private var waiters: [CheckedContinuation<Ending, Never>] = []

  init(
    id: DispatchID,
    records: any RecordStoring,
    output: any OutputStoring,
    files: any LaunchFileWriting,
  ) {
    self.id = id
    self.records = records
    self.output = output
    self.files = files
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
  }

  func settled() async -> Ending {
    if let ending {
      return ending
    }
    return await withCheckedContinuation { waiters.append($0) }
  }
}
