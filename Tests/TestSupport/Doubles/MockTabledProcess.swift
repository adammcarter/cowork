import CoworkTransport
import CoworkWorkers
import Darwin
import Foundation

/// The predecessor's worker in a crash proof, with its pid in a
/// `MockProcessTable` rather than the kernel.
///
/// It says "ready" and then, if it is the kind that stops, ignores TERM and
/// runs until the table says it is gone; otherwise it says "done" and exits 0.
/// Like `MockInterruptedProcess`, a stop held at the "duringStop" cut cannot
/// finish on behalf of the abandoned predecessor.
public final class MockTabledProcess: ProcessHandle, Sendable {
  public let pid: Int32
  public let events: AsyncStream<ProcessEvent>
  private let processes: MockProcessTable
  private let owner: MockInterruptedStorage
  private let duringStop: Bool
  /// "pulled" each time the reader asks for the next event.
  private let counts = Tally()

  public init(
    _ pid: Int32,
    processes: MockProcessTable,
    owner: MockInterruptedStorage,
    stops: Bool,
    duringStop: Bool,
  ) {
    self.pid = pid
    self.processes = processes
    self.owner = owner
    self.duringStop = duringStop
    let said = stops ? ["ready\n"] : ["ready\n", "done\n"]
    events = AsyncStream(unfolding: { [counts] in
      counts.add("pulled")
      let step = counts.count("pulled") - 1
      if step < said.count {
        return .output(.stdout, Data(said[step].utf8))
      }
      guard step == said.count else { return nil }
      if !stops {
        processes.exit(pid, code: 0)
      }
      return await Self.ending(processes.exit(of: pid, as: Waiter()))
    })
  }

  /// Returns once the reader has taken "ready" and asked for what follows,
  /// which it does only after handling it; or on cancellation.
  public func passedReady() async {
    await counts.reach("pulled", 2)
  }

  public func stop(gracePeriod _: Duration) async {
    if duringStop {
      processes.send(SIGTERM, to: pid)
      await owner.cut.checkpoint("duringStop")
    }
    guard await owner.alive else { return }
    // Only the successor's grace is under proof; the predecessor's is not.
    processes.send(SIGTERM, to: -pid)
    processes.send(SIGKILL, to: -pid)
  }

  private static func ending(_ ready: Ready) -> ProcessEvent? {
    guard case let .exited(status) = ready, let status else { return nil }
    let signal = status & 0x7F
    return signal == 0 ? .exited((status >> 8) & 0xFF) : .signalled(signal)
  }
}
