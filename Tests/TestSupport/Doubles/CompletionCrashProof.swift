import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing

/// Cross-owner acceptance over actual record/output files, actual file locks,
/// and actual workers. Only predecessor execution at the named cut is simulated.
public struct CompletionCrashProof: Sendable {
  private let stage: DaemonStage
  private let root: URL
  private let records: FileRecordStore
  private let output: FileOutputStore
  private let owner: MockInterruptedStorage
  private let locks = MockAbandonableLocks()
  private let files: LaunchFileWriter
  private let launches: MockInterruptedLaunchers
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
    launches = MockInterruptedLaunchers(
      owner: owner,
      files: files,
      stops: cut.stops,
      duringStop: cut == .duringStop,
    )
  }

  public func run(skipClaimFirst: Bool = false) async throws {
    let predecessor = DaemonRig(
      stage: stage,
      recordsPath: root.path,
      records: owner,
      output: owner,
      locking: locks,
      launchers: launches,
    )
    let successor = DaemonRig(
      stage: stage,
      recordsPath: root.path,
      records: FileRecordStore(root: root),
      output: FileOutputStore(root: root),
      locking: FileLock(),
    )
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
      let waits = Waits(records: FileRecordStore(root: root))
      let waiting = Task { await waits.wait(for: id, bound: .seconds(4)) }
      if skipClaimFirst {
        #expect(await turning(stage.clock, until: {
          await successor.daemon.attachments.holding(id)?.handle != nil
        }))
      } else {
        second = successor.start().0
        await greet(successor)
      }
      try await assertRecovered(successor, ending: chosen, waits: waits, waiting: waiting)
    } catch {
      await cleanUp(predecessor, first: first, successor: successor, second: second)
      throw error
    }
    await cleanUp(predecessor, first: first, successor: successor, second: second)
  }
}

private extension CompletionCrashProof {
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
    #expect(await eventually { await launches.processes.count == 1 })
    if cut.stops {
      #expect(await eventually {
        let bytes = try? await output.read(.stdout, of: id).bytes
        return bytes.map { String(decoding: $0, as: UTF8.self).contains("ready") } ?? false
      })
      await predecessor.signals.deliverStop()
    }
    #expect(await eventually { await owner.cut.isHolding })
    let process = try #require(await launches.processes.first)
    #expect((SystemProcessIdentity().startTime(of: process.pid) != nil) == cut.stops)
    #expect(FileManager.default.fileExists(atPath: files.toolServerConfigPath(for: id)))
    #expect(try await records.read(id)?.completion == nil)
    #expect(try await output.read(.stdout, of: id).sealed == (cut == .afterSeal))
  }

  func assertPending(held: Bool) async {
    let expected: RecordStoreFailure = held ? .custodyHeld(id) : .uncompleted(id)
    await #expect(throws: expected) { try await records.remove(id) }
    #expect(await Waits(records: FileRecordStore(root: root)).wait(for: id, bound: .zero)
      == .boundElapsed(after: .zero, waitsRunOut: 1))
  }

  func greet(_ rig: DaemonRig) async {
    let session = await rig.attach()
    await session.greeted()
  }

  func assertRecovered(
    _ successor: DaemonRig, ending: Ending, waits: Waits, waiting: Task<Waited, Never>,
  ) async throws {
    // A stopping cut leaves a TERM-ignoring worker; the successor's grace
    // before KILL is the rig's manual clock, turned while the real one is watched.
    #expect(await eventually {
      stage.clock.advance(by: .seconds(1))
      return await (try? records.read(id))?.completion != nil
    })
    for process in await launches.processes {
      #expect(SystemProcessIdentity().startTime(of: process.pid) == nil)
    }
    for stream in WorkerStream.allCases {
      #expect(try await output.read(stream, of: id).sealed)
    }
    #expect(!FileManager.default.fileExists(atPath: files.toolServerConfigPath(for: id)))
    #expect(try await records.read(id)?.ending == ending)
    #expect(try await records.read(id)?.completion?.processObserved == cut.stops)
    #expect(await waiting.value == .ended(ending))
    #expect(await waits.wait(for: id, bound: .zero) == .ended(ending))
    #expect(await eventually { await successor.daemon.attachments.liveCount == 0 })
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
      await process.stop(gracePeriod: .zero)
    }
    if let second {
      await successor.stop(second)
    }
    await owner.cut.release()
    await predecessor.stop(first)
  }
}
