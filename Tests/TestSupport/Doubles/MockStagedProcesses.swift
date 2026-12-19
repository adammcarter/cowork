import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation
import Synchronization

/// `ProcessDiscovering` over a staged world of processes: the survey's tests
/// drive this and never scan the real machine.
///
/// A staged process answers an identity, a mark, and whether SIGKILL removes
/// it. Every scan is counted, so a test can prove a rescan was a FRESH look
/// rather than a re-read of the first answer.
public final class MockStagedProcesses: ProcessDiscovering, Sendable {
  /// One process in the staged world.
  public struct Staged: Sendable {
    public var pid: Int32
    public var group: Int32
    public var started: ProcessStartTime
    public var mark: DispatchMark
    /// False when SIGKILL leaves it running, as a stopped or wedged process
    /// would.
    public var killable: Bool
    /// True for an un-reaped corpse: still listed, no identity to read.
    public var corpse: Bool

    public init(
      pid: Int32,
      group: Int32,
      started: ProcessStartTime = ProcessStartTime(seconds: 100, microseconds: 1),
      mark: DispatchMark = .unmarked,
      killable: Bool = true,
      corpse: Bool = false,
    ) {
      self.pid = pid
      self.group = group
      self.started = started
      self.mark = mark
      self.killable = killable
      self.corpse = corpse
    }
  }

  private struct World {
    var processes: [Staged]
    var scans = 0
    var signalled: [Int32] = []
    var refuseScan = false
  }

  private let world: Mutex<World>

  public init(_ processes: [Staged] = [], refuseScan: Bool = false) {
    world = Mutex(World(processes: processes, refuseScan: refuseScan))
  }

  /// How many fresh full scans the survey performed.
  public var scans: Int {
    world.withLock { $0.scans }
  }

  /// Every pid the survey signalled, in order.
  public var signalled: [Int32] {
    world.withLock { $0.signalled }
  }

  public func livePIDs() throws -> [Int32] {
    try world.withLock { world in
      if world.refuseScan {
        throw Refused()
      }
      world.scans += 1
      return world.processes.map(\.pid)
    }
  }

  public func identity(of pid: Int32) -> ProcessIdentity? {
    world.withLock { world in
      guard let staged = world.processes.first(where: { $0.pid == pid }), !staged.corpse
      else { return nil }
      return ProcessIdentity(started: staged.started, group: staged.group)
    }
  }

  public func mark(of pid: Int32) -> DispatchMark {
    world.withLock { world in
      world.processes.first(where: { $0.pid == pid })?.mark ?? .unreadable
    }
  }

  public func signalIdentified(_ pid: Int32, _: Int32) -> Int32 {
    world.withLock { world in
      world.signalled.append(pid)
      guard let index = world.processes.firstIndex(where: { $0.pid == pid }) else { return -1 }
      if world.processes[index].killable {
        world.processes.remove(at: index)
      }
      return 0
    }
  }

  /// The kernel would not answer the scan.
  public struct Refused: Error, Sendable {
    public init() {}
  }
}
