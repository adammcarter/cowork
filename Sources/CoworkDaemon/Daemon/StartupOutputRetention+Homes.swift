import CoworkRecords
import CoworkTransport
import CoworkWorkers
import Foundation

extension StartupOutputRetention {
  /// Startup precedes admission. Any unreadable record or held custody claim
  /// leaves the home alone; the newest member, not its original owner, ages it.
  func sweepHomes(before cutoff: Date) async {
    guard let root = records.workspaceRoot?.deletingLastPathComponent(),
          let inventory = try? await records.inventory(), inventory.refusals.isEmpty else { return }
    do { try LegacyRecordRoot(root: root).requireNative() } catch { return }
    let groups = Dictionary(grouping: inventory.records.filter {
      $0.launchFacts?.isolatedHome != nil
    }, by: { $0.launchFacts?.isolatedHome })
    let homes = isolatedHomes(root: root)
    for (home, members) in groups {
      guard let home, members.allSatisfy({ record in
        !record.id.isLegacy && record.ending != nil && record.settlementFault == nil
          && record.completion?.processObserved == true
          && record.completion?.notes.isEmpty == true
          && (record.completion?.at ?? .distantFuture) < cutoff
      }) else { continue }
      var claims: [any LockHolding] = []
      do {
        for member in members {
          try await claims.append(FileLock().takeOwnership(
            at: root.appending(path: ".draining/\(member.id.value)").path,
          ))
        }
        try await homes.reclaim(home)
      } catch {
        // Missing, replaced, foreign or currently claimed homes are never deleted.
      }
      for claim in claims {
        await claim.release()
      }
    }
  }
}
