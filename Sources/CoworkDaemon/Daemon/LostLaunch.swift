import CoworkContract
import CoworkRecords
import CoworkTransport
import CoworkWorkers
import Foundation

/// An unowned process has no observer or signal path, but still owes durable
/// settlement. Once its process is proven gone, what its kept stream says is
/// read as an adopted one's is; until then the stream may still be growing,
/// and nothing is judged from it.
struct LostLaunch: LaunchHandle {
  let id: DispatchID
  private let settlement: any Settling
  private let output: any OutputStoring
  private let ending: Ending

  init(
    record: Record,
    records: any RecordStoring,
    output: any OutputStoring,
    sealSecrets: Set<String> = [],
    provenGone: Bool,
  ) {
    id = record.id
    self.output = output
    settlement = Settlements.recording(
      record.id,
      records: records,
      output: output,
      sealSecrets: sealSecrets,
      keptStream: provenGone ? LostStreamJudge(record: record, secrets: sealSecrets) : nil,
    )
    ending = Ending(
      state: .lost,
      at: Date(),
      reason: "worker process identity no longer matches or cannot be verified; "
        + "no process signalled",
    )
  }

  func cancel() {}

  func settled() async throws(SettlementFault) -> Ending {
    // Nobody was reading these channels when their owner went away, so neither
    // reached an end-of-file anybody saw.
    for stream in WorkerStream.allCases {
      try? await output.recordEnding(.lostOwner, for: stream, of: id)
    }
    await settlement.settle(
      ending,
      processObserved: false,
      notes: [
        "process identity unproven; exit or stop could not be verified; no process signalled",
      ],
    )
    return try await settlement.settled()
  }
}
