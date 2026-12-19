import CoworkContract
import CoworkRecords
import Foundation

/// THE CARRIERS THAT OUTLIVED THEIR DISPATCHES.
///
/// A carrier is prose a caller put in front of one worker. Left on disk after
/// the process that owned it died, it is residue that a later worker must never
/// be launched through. Startup is where it goes, before anything is served:
/// a station that only reconciled on its way into a dispatch would leave the
/// residue reachable by whatever started first.
///
/// Liveness is read from the record, never from the file: a dispatch with no
/// durable completion is still somebody's, and its carrier is left exactly
/// where it is. A directory that will not go is a note, never a claimed removal.
struct StandingReconciliation {
  let root: URL
  let records: any RecordStoring
  let files: FileManager = .default

  func reconcile() async -> [String] {
    let standing = root.appending(path: "standing")
    guard let names = try? files.contentsOfDirectory(atPath: standing.path) else { return [] }
    var notes: [String] = []
    for name in names.sorted() where !name.hasPrefix(".") {
      guard let id = DispatchID(name) else {
        // Only cowork writes here, so a name that is not a dispatch id is
        // somebody else's and is reported rather than removed.
        notes.append("cowork: standing tree holds an unrecognised entry: \(name)")
        continue
      }
      let record = try? await records.read(id)
      guard record == nil || record?.completion != nil else { continue }
      do { try files.removeItem(at: standing.appending(path: name)) } catch {
        notes.append(
          "cowork: standing carrier residue could not be reconciled at \(name): \(error)",
        )
      }
    }
    return notes
  }
}
