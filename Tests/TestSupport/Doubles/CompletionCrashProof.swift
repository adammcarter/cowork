import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import CoworkWorkers
import Darwin
import Foundation
import Testing

/// Cross-owner acceptance over actual record/output files and actual file
/// locks. The predecessor's execution at the named cut is simulated, and its
/// worker's pid lives in a made-up process table that the successor adopts,
/// observes and stops through, so no real process runs and nothing waits on
/// the wall clock.
public struct CompletionCrashProof: Sendable {
  private let stage: DaemonStage
  private let root: URL
  private let records: FileRecordStore
  private let output: FileOutputStore
  private let owner: MockInterruptedStorage
  private let locks = MockAbandonableLocks()
  private let files: LaunchFileWriter
  private let launches: MockTabledLaunchers
  private let processes = MockProcessTable()
  /// The successor's waiters re-read disk on this dial, turned by the proof.
  private let rereading = ManualClock()
  private let cut: CompletionCut
  private let id = DaemonStage.id(1)

  public init(_ cut: CompletionCut) throws {
    self.cut = cut
    stage = try DaemonStage()
    root = stage.root.url.appending(path: "records")
    records = FileRecordStore(root: root)
    output = FileOutputStore(root: root)
    owner = MockInterruptedStorage(records: records, output: output)
    files = LaunchFileWriter(records: owner, scratch: stage.root.url.path)
    launches = MockTabledLaunchers(
      owner: owner,
      files: files,
      processes: processes,
      stops: cut.stops,
      duringStop: cut == .duringStop,
    )
  }

  public func run(skipClaimFirst: Bool = false) async throws {
    let predecessor = predecessorRig()
    let successor = successorRig()
    await owner.cut.hold(cut.rawValue)
    let (first, _) = predecessor.start()
    var second: Task<Departure, Never>?
    do {
      try await reachCut(predecessor)
      let chosen = try #require(try await records.read(id)?.ending)
      if skipClaimFirst {
        second = successor.start().0
        await greet(successor)
        #expect(await successor.daemon.attachments.liveCount == 0)
        await assertPending(held: true)
      }
      await owner.abandon()
      await locks.abandon()
      await assertPending(held: false)
      let waits = waits()
      let answered = Tally()
      let waiting = Task {
        let waited = await waits.wait(for: id, bound: .seconds(4))
        answered.add("answered")
        return waited
      }
      if skipClaimFirst {
        // Adopting takes the successor's ticks; the fact is checked each time
        // what it holds changes, so no budget of turns can run out under load.
        try #require(await ticking(stage.clock, by: .seconds(60)) {
          await successor.held.until {
            await successor.daemon.attachments.holding(id)?.handle != nil
          }
        })
      } else {
        second = successor.start().0
        await greet(successor)
      }
      try await assertRecovered(
        successor,
        ending: chosen,
        waits: waits,
        waiting: waiting,
        answered: answered,
      )
    } catch {
      await cleanUp(predecessor, first: first, successor: successor, second: second)
      throw error
    }
    await cleanUp(predecessor, first: first, successor: successor, second: second)
  }
}

private extension CompletionCrashProof {
  /// The daemon that dies at the cut: it writes through the interrupted
  /// storage and the abandonable locks, and launches the tabled worker.
  func predecessorRig() -> DaemonRig {
    DaemonRig(
      stage: stage,
      recordsPath: root.path,
      records: owner,
      output: owner,
      locking: locks,
      launchers: launches,
      processes: processes,
    )
  }

  /// The daemon that takes over: plain files, real locks, the same table.
  func successorRig() -> DaemonRig {
    DaemonRig(
      stage: stage,
      recordsPath: root.path,
      records: FileRecordStore(root: root),
      output: FileOutputStore(root: root),
      locking: FileLock(),
      processes: processes,
    )
  }

  func reachCut(_ predecessor: DaemonRig) async throws {
    let session = await predecessor.attach()
    await session.greeted()
    let request = stage.request(1, workspace: stage.root.url.path)
    await session.ask(.start(LaunchRequest(
      id: request.id,
      intent: request.intent,
      origin: request.origin,
      invocation: request.invocation,
      toolServers: [ToolServerRequest(name: "proof")],
    ), row: "c"))
    try #require(await launches.until { $0.processes.count == 1 })
    let process = try #require(await launches.processes.first)
    if cut.stops {
      await process.passedReady()
      let bytes = try await output.read(.stdout, of: id).bytes
      #expect(String(decoding: bytes, as: UTF8.self).contains("ready"))
      await predecessor.signals.deliverStop()
    }
    try #require(await owner.cut.until { $0.isHolding })
    #expect(processes.isAlive(process.pid) == cut.stops)
    #expect(FileManager.default.fileExists(atPath: files.toolServerConfigPath(for: id)))
    #expect(try await records.read(id)?.completion == nil)
    #expect(try await output.read(.stdout, of: id).sealed == (cut == .afterSeal))
  }

  func assertPending(held: Bool) async {
    let expected: RecordStoreFailure = held ? .custodyHeld(id) : .uncompleted(id)
    await #expect(throws: expected) { try await records.remove(id) }
    #expect(await waits().wait(for: id, bound: .zero)
      == .boundElapsed(after: .zero, waitsRunOut: 1))
  }

  /// A fresh registry's waits over the same disk, with both its dials manual:
  /// the bound is never reached, and re-reading happens when the proof turns.
  func waits() -> Waits {
    Waits(records: FileRecordStore(root: root), clock: ManualClock(), rereading: rereading)
  }

  func greet(_ rig: DaemonRig) async {
    let session = await rig.attach()
    await session.greeted()
  }

  func assertRecovered(
    _ successor: DaemonRig,
    ending: Ending,
    waits: Waits,
    waiting: Task<Waited, Never>,
    answered: Tally,
  ) async throws {
    // A stopping cut leaves a TERM-ignoring worker; the successor's grace
    // before KILL is the rig's manual clock, turned while the waiter, which
    // re-reads disk on its own dial, waits for durable completion.
    try #require(await ticking(stage.clock, by: .seconds(1)) {
      await ticking(rereading, by: .milliseconds(25)) {
        await answered.until("answered") { answered.count("answered") > 0 }
      }
    })
    #expect(try await records.read(id)?.completion != nil)
    for process in await launches.processes {
      #expect(!processes.isAlive(process.pid))
      // A stopping cut's worker ignores TERM, so only the successor's KILL ends it.
      #expect(processes.wasDelivered(SIGKILL, to: -process.pid) == cut.stops)
    }
    for stream in WorkerStream.allCases {
      #expect(try await output.read(stream, of: id).sealed)
    }
    #expect(!FileManager.default.fileExists(atPath: files.toolServerConfigPath(for: id)))
    #expect(try await records.read(id)?.ending == ending)
    #expect(try await records.read(id)?.completion?.processObserved == cut.stops)
    #expect(await waiting.value == .ended(ending))
    #expect(await waits.wait(for: id, bound: .zero) == .ended(ending))
    #expect(await ticking(stage.clock, by: .seconds(1)) {
      await successor.held.until { await successor.daemon.attachments.liveCount == 0 }
    })
    #expect(await stage.spawner.specs.isEmpty, "the successor never relaunches the business action")
    if await (try? records.read(id))?.completion != nil {
      do { try await records.remove(id) } catch {
        Issue.record("completed and released record: \(error)")
      }
      #expect(try await records.read(id) == nil)
    }
  }

  func cleanUp(
    _ predecessor: DaemonRig,
    first: Task<Departure, Never>,
    successor: DaemonRig,
    second: Task<Departure, Never>?,
  ) async {
    // Keep the predecessor frozen until every successor assertion has run.
    for process in await launches.processes {
      processes.send(SIGKILL, to: -process.pid)
    }
    if let second {
      await successor.stop(second)
    }
    await owner.cut.release()
    await predecessor.stop(first)
  }
}
