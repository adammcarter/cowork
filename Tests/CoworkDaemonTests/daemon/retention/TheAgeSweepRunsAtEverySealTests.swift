import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A timer would be a sweep running beside somebody's live launches, and a root
/// nobody touches should never expire. So the age rule runs where work happens:
/// a seal ages what is already past its age, and the byte ceiling goes with it.
@Suite("daemon.retention.the-age-sweep-runs-at-every-seal")
struct TheAgeSweepRunsAtEverySealTests {
  // @use-case:daemon.retention.the-age-sweep-runs-at-every-seal#unit-tests.a-seal-ages-the-transcripts-already-past-the-configured-age
  @Test func `a seal ages the transcripts already past the configured age`() async throws {
    let stage = try SealStage()
    let running = stage.start()
    let session = await stage.attach()

    let expired = try await stage.put(5, sealedAgo: 600, completion: stage.resolved)
    let fresh = try await stage.put(6, sealedAgo: 0, completion: stage.resolved)
    try await stage.dispatch(1, on: session)

    #expect(try await stage.bytes(of: expired) == 0, "the expired transcript survived a seal")
    #expect(try await stage.bytes(of: fresh) == 10)
    #expect(
      try await stage.bytes(of: DaemonStage.id(1)) == SealStage.dispatched,
      "its own seal swept it",
    )
    #expect(try await stage.records.list().count == 3, "a sweep removed a record")
    await stage.stop(running)
  }

  // @use-case:end daemon.retention.the-age-sweep-runs-at-every-seal#unit-tests.a-seal-ages-the-transcripts-already-past-the-configured-age

  // @use-case:daemon.retention.the-age-sweep-runs-at-every-seal#unit-tests.the-seal-sweep-keeps-every-dispatch-the-startup-pass-would-keep
  @Test func `the seal sweep keeps every dispatch the startup pass would keep`() async throws {
    let stage = try SealStage()
    let running = stage.start()
    let session = await stage.attach()

    let swept = try await stage.put(5, sealedAgo: 600, completion: stage.resolved)
    let unfinished = try await stage.put(6, sealedAgo: 600, completion: nil)
    let unobserved = try await stage.put(
      7, sealedAgo: 600, completion: Completion(at: stage.old, processObserved: false),
    )
    let unproven = Completion(at: stage.old, processObserved: true, notes: ["cleanup unproven"])
    let noted = try await stage.put(8, sealedAgo: 600, completion: unproven)
    let held = try await stage.put(9, sealedAgo: 600, completion: stage.resolved)
    let claim = try await FileLock().takeOwnership(
      at: stage.root.url.appending(path: ".draining/\(held.value)").path,
    )

    try await stage.dispatch(1, on: session)

    #expect(try await stage.bytes(of: swept) == 0)
    for kept in [unfinished, unobserved, noted, held] {
      #expect(try await stage.bytes(of: kept) == 10)
    }
    #expect(try await stage.records.list().count == 6)
    await claim.release()
    await stage.stop(running)
  }

  // @use-case:end daemon.retention.the-age-sweep-runs-at-every-seal#unit-tests.the-seal-sweep-keeps-every-dispatch-the-startup-pass-would-keep

  // @use-case:daemon.retention.the-age-sweep-runs-at-every-seal#unit-tests.nothing-is-swept-by-a-daemon-that-seals-nothing
  @Test func `nothing is swept by a daemon that seals nothing`() async throws {
    let stage = try SealStage()
    let running = stage.start()
    _ = await stage.attach()

    let expired = try await stage.put(5, sealedAgo: 600, completion: stage.resolved)
    for number in 2 ... 4 {
      _ = await stage.attach(session: "s_\(number)")
    }

    #expect(try await stage.bytes(of: expired) == 10, "attaching sessions swept a transcript")
    await stage.stop(running)
  }
  // @use-case:end daemon.retention.the-age-sweep-runs-at-every-seal#unit-tests.nothing-is-swept-by-a-daemon-that-seals-nothing
}

private extension TheAgeSweepRunsAtEverySealTests {
  /// A real daemon, its own launcher and a real worker, over a records root
  /// with planted history beside it.
  struct SealStage: Sendable {
    let root: TemporaryRoot
    let stage: DaemonStage
    let daemon: Daemon
    let fixture: RetentionFixture
    let old = Date(timeIntervalSince1970: 1)

    var records: FileRecordStore {
      fixture.records
    }

    var resolved: Completion {
      Completion(at: old, processObserved: true)
    }

    init() throws {
      root = try TemporaryRoot()
      try """
      schema = 1
      [cli.c]
      approval = "auto"
      executable = "/usr/bin/printf"
      args = ["{task}"]
      task_delivery = "argv"
      output = "raw"
      verdict = "exit_code"
      [retention]
      ttl_seconds = 1
      """.write(toFile: root.configuration, atomically: true, encoding: .utf8)
      fixture = try RetentionFixture(root: root)
      stage = try DaemonStage(at: root.configuration)
      daemon = Daemon(
        configurationPath: root.configuration,
        recordsPath: root.url.path,
        build: DaemonStage.build,
        executablePath: DaemonStage.ownPath,
        locking: stage.lock,
        detaching: stage.detacher,
        signals: stage.signals,
        accepting: stage.acceptor,
        configuration: ConfigurationFile(at: root.configuration),
        records: fixture.records,
        launchers: nil,
        credentialFile: CredentialFile(besides: root.configuration),
        clock: stage.clock,
        wall: stage.clock,
        failures: MemoryFailureReporter(),
      )
    }

    func start() -> Task<Departure, Never> {
      Task { await daemon.run() }
    }

    func stop(_ running: Task<Departure, Never>) async {
      await stage.signals.deliverStop()
      _ = await running.value
    }

    /// A session that is serving, so nothing below can be the startup sweep.
    func attach(session: String = "s_one") async -> MemorySession {
      let attached = MemorySession(saying: stage.hello(
        session: session, recordsPath: root.url.path,
      ))
      await stage.acceptor.hand(attached)
      _ = await eventually { await attached.greeting != nil }
      return attached
    }

    /// A sealed transcript from some earlier run, aged by its own ledger.
    func put(_ number: Int, sealedAgo: Double, completion: Completion?) async throws -> DispatchID {
      try await fixture.put(
        number,
        sealedAt: stage.clock.date.addingTimeInterval(-sealedAgo),
        completion: completion,
      )
    }

    /// One real worker, waited on until its record is complete — which is after
    /// the seal, and so after the sweep the seal ran.
    /// What the worker prints: the caller's brief with cowork's denial rule in
    /// front of it, which is what the row is handed.
    static var dispatched: Int {
      DenialRule.ahead(of: "0123456789").utf8.count
    }

    func dispatch(_ number: Int, on session: MemorySession) async throws {
      await session.ask(.start(
        stage.request(number, task: "0123456789", workspace: root.url.path), row: "c",
      ))
      let id = DaemonStage.id(number)
      #expect(await eventually {
        guard let record = try? await fixture.records.read(id) else { return false }
        return record.completion != nil
      })
    }

    func bytes(of id: DispatchID) async throws -> Int {
      try await fixture.output.read(.stdout, of: id).bytes.count
    }
  }
}
