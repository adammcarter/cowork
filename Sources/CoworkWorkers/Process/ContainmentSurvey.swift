import CoworkContract
import CoworkRecords
import Darwin

/// Scan, identity-check, signal, rescan fresh, verdict.
///
/// Run after the process group has been signalled and before settlement is
/// written. `clean` only when the declared mechanisms ran and found no verified
/// survivor; survivors that outlive the bounded rescans are counted; a required
/// action that could not be performed is a fault.
public struct ContainmentSurvey: ContainmentSurveying {
  /// How many fresh rescans a signalled survivor is granted before it is
  /// counted. A COUNT of scans rather than a wall-clock deadline, and with no
  /// sleep between them, both deliberately.
  ///
  /// The count: a clock bound makes the VERDICT depend on how starved the
  /// scheduler is — a kill that worked would read as survivors purely because
  /// the machine was busy between two looks. The absence of a pause: a
  /// SIGKILLed process stops answering the kernel orders of magnitude faster
  /// than one full scan costs, so the scans themselves are the pacing, and they
  /// scale with the machine.
  static let rescans = 6

  let discovery: any ProcessDiscovering

  public init(discovery: any ProcessDiscovering) {
    self.discovery = discovery
  }

  public func survey(_ id: DispatchID, group: ProcessGroup?) async -> Containment {
    let trusted = trustedGroup(group)
    // Signalled once each. Re-signalling buys nothing — the signal was
    // SIGKILL — and the rescan is what decides whether it took.
    var signalled: Set<Int32> = []
    var remaining = Self.rescans
    do {
      while true {
        let survivors = try await verified(id, group: trusted)
        if survivors.isEmpty {
          return .clean
        }
        for pid in survivors where !signalled.contains(pid) {
          _ = discovery.signalIdentified(pid, SIGKILL)
          signalled.insert(pid)
        }
        guard remaining > 0 else { return .survivors(survivors.count) }
        remaining -= 1
      }
    } catch {
      // A required action failed — the search could not look, so it must not
      // report that looking found nothing.
      return .fault
    }
  }

  /// The group identifier, only while it still means what it meant at spawn.
  ///
  /// The leader is normally reaped before this runs, which frees its number. If
  /// something else has since taken it, every process in "that group" is a
  /// stranger, and signalling them would be the damage this whole search exists
  /// to prevent. A number nobody currently holds is still trusted: a fresh
  /// process is its own group leader, so it cannot wear this pgid without also
  /// wearing this pid.
  private func trustedGroup(_ group: ProcessGroup?) -> Int32? {
    guard let group, group.leader > 1, let started = group.started else { return nil }
    guard let leader = discovery.identity(of: group.leader) else { return group.leader }
    return leader.started == started ? group.leader : nil
  }

  /// One fresh full scan, reduced to the live processes the union identifies as
  /// this dispatch's. Identity is read first per pid, so no number is ever
  /// signalled ahead of its identity check — and a pid with no identity is
  /// gone, zombies included, whatever list it still appears on.
  ///
  /// The process running the survey is never one of them, whatever mark or
  /// group it was started with: it is the daemon every other dispatch relies on.
  private func verified(_ id: DispatchID, group: Int32?) async throws -> [Int32] {
    var survivors: [Int32] = []
    // @use-case:workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#never-itself
    let own = getpid()
    for pid in try await discovery.livePIDs() where pid != own {
      // @use-case:end workers.containment.every-cli-ending-is-surveyed-and-clean-is-earned#never-itself
      guard let identity = discovery.identity(of: pid) else { continue }
      guard isThisDispatchs(pid, identity, id: id, group: group) else { continue }
      survivors.append(pid)
    }
    return survivors
  }

  /// A pid is this dispatch's when its mark equals the EXACT dispatch id, or
  /// when it is in the dispatch's still-trusted group. Nothing else: a stranger
  /// outside both is a process the search may simply not see, and suspicion is
  /// not identification, so it is never signalled either.
  private func isThisDispatchs(
    _ pid: Int32,
    _ identity: ProcessIdentity,
    id: DispatchID,
    group: Int32?,
  ) -> Bool {
    if case let .marked(marked) = discovery.mark(of: pid), marked == id {
      return true
    }
    guard let group else { return false }
    // The leader's own corpse is not a survivor: it has no identity to read,
    // so it never reaches here. A leader that is still ALIVE with the identity
    // it was spawned with is the worker itself, and IS one.
    return identity.group == group
  }
}
