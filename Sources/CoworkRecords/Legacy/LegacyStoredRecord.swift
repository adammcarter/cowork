import Foundation

/// The legacy Stored projection, never a writable or adoptable next record.
struct LegacyStoredRecord: Decodable {
  let version: Int?
  let id: String
  let backend: String
  let intent: String?
  let state: String
  let verdictState: String?
  let verdictDiagnostics: [String]?
  let root: String?
  let workerStartedSeconds: Double?
  let continuationHandle: String?
  let tags: [String]?
  let deadlineUnixSeconds: Double?

  func record(expected: DispatchID) throws(RecordStoreFailure) -> Record {
    guard expected.isLegacy, id == expected.value, (0 ... 11).contains(version ?? 0) else {
      throw .unreadable(expected, "legacy record id or version is invalid")
    }
    let live = ["queued", "launching", "running", "awaiting_input"].contains(state)
    guard live || DispatchState(rawValue: state)?.isEnding == true
      || ["needs_input", "blocked"].contains(state)
    else {
      throw .unreadable(expected, "unknown legacy state: \(state)")
    }
    guard verdictState == nil || verdictState == state else {
      throw .unreadable(expected, "legacy state contradicts its verdict")
    }
    // Legacy Stored has no dispatch/completion timestamp. A missing worker birth
    // remains the unknown sentinel, never a timestamp derived from file metadata.
    let started = workerStartedSeconds.map(Date.init(timeIntervalSince1970:)) ?? .distantPast
    let ending: Ending? = live ? nil : Ending(
      state: ["needs_input", "blocked"]
        .contains(state) ? .failed : DispatchState(rawValue: state) ?? .failed,
      at: .distantPast,
      reason: "legacy state: \(state); ending time unrecorded. "
        + (verdictDiagnostics ?? []).joined(separator: "; "),
    )
    var record = Record(
      id: expected,
      backend: backend,
      intent: intent ?? "Legacy dispatch",
      origin: Origin(session: root ?? "legacy:unknown", host: "legacy"),
      startedAt: started,
      tags: tags,
      continuation: continuationHandle,
      ending: ending,
      settlementFault: "Legacy-origin history is unproven; the legacy daemon owns this worker. "
        +
        "Next never adopts or signals legacy workers; timestamps may be unrecorded.",
    )
    record.predecessorInheritanceProven = false
    record.launchDeadline = deadlineUnixSeconds.map(Date.init(timeIntervalSince1970:))
    return record
  }
}
