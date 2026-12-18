import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite(
  "daemon.configuration.configured-retention-trims-real-worker-output",
  .timeLimit(.minutes(1)),
)
struct ConfiguredRetentionTrimsRealWorkerOutputTests {
  // @use-case:daemon.configuration.configured-retention-trims-real-worker-output#unit-tests.startup-retention-trims-a-real-workers-output-on-disk
  /// The worker is a printf-shaped row answered by a made-up spawner; its
  /// output is written through the daemon's real store to files on disk.
  /// A worker now prints cowork's denial rule ahead of the brief, so a ceiling
  /// meant to sit ABOVE the whole output is spelled as one; `nil` keeps it all.
  @Test(arguments: [
    ("live_bytes_per_source = 0", 0),
    ("live_bytes_per_source = 4", 4),
    ("live_bytes_per_source = 4096", nil),
    ("live_bytes_total = 4", 4),
    ("", nil),
  ] as [(String, Int?)])
  func `startup retention trims a real workers output on disk`(
    setting: String, ceiling: Int?,
  ) async throws {
    let root = try TemporaryRoot()
    let stage = try DaemonStage(at: root.configuration)
    try writeConfiguration(setting, at: root.configuration)
    let recordsRoot = root.url.appending(path: "records")
    let records: any RecordStoring = FileRecordStore(root: recordsRoot)
    let output: any OutputStoring = FileOutputStore(root: recordsRoot)
    let daemon = daemon(stage, recordsRoot: recordsRoot, records: records)
    let running = Task { await daemon.run() }
    let session = MemorySession(saying: stage.hello(recordsPath: recordsRoot.path))
    await stage.acceptor.hand(session)
    await session.ask(.start(
      stage.request(1, task: "0123456789", workspace: root.url.path),
      row: "c",
    ))
    try #require(await Self.settled(1, on: session))
    #expect(try await output.read(.stdout, of: DaemonStage.id(1)).sealed)
    await stage.signals.deliverStop()
    #expect(await running.value == .stopped)
    let captured = try await output.read(.stdout, of: DaemonStage.id(1))
    let printed = DenialRule.ahead(of: "0123456789").utf8
    let kept = ceiling ?? printed.count
    #expect(captured.bytes == Data(printed.suffix(kept)))
    #expect(captured.droppedBytes == printed.count - kept)
    #expect(try await records.read(DaemonStage.id(1))?.state == .succeeded)
    let file = recordsRoot.appending(path: "dispatches/\(DaemonStage.id(1).value)/stdout.log")
    #expect(try Data(contentsOf: file).count == kept)
  }

  // @use-case:end daemon.configuration.configured-retention-trims-real-worker-output#unit-tests.startup-retention-trims-a-real-workers-output-on-disk

  // @use-case:daemon.configuration.configured-retention-trims-real-worker-output#unit-tests.a-configuration-reload-preserves-the-daemons-shared-startup-budget
  @Test func `a configuration reload preserves the daemons shared startup budget`() async throws {
    let root = try TemporaryRoot()
    let stage = try DaemonStage(at: root.configuration)
    try writeConfiguration("live_bytes_per_source = 4", at: root.configuration)
    let recordsRoot = root.url.appending(path: "records")
    let records: any RecordStoring = FileRecordStore(root: recordsRoot)
    let output: any OutputStoring = FileOutputStore(root: recordsRoot)
    let service = daemon(stage, recordsRoot: recordsRoot, records: records)
    let running = Task { await service.run() }
    for number in 1 ... 2 {
      let session = MemorySession(saying: stage.hello(
        session: "s_\(number)", recordsPath: recordsRoot.path,
      ))
      await stage.acceptor.hand(session)
      await session.ask(.start(
        stage.request(number, task: "0123456789", workspace: root.url.path), row: "c",
      ))
      try #require(await Self.settled(number, on: session))
      #expect(try await output.read(.stdout, of: DaemonStage.id(number)).sealed)
      #expect(try await output.read(.stdout, of: DaemonStage.id(number)).bytes == Data("6789".utf8))
      try writeConfiguration("live_bytes_per_source = 0", at: root.configuration)
    }
    await stage.signals.deliverStop()
    #expect(await running.value == .stopped)
  }

  // @use-case:end daemon.configuration.configured-retention-trims-real-worker-output#unit-tests.a-configuration-reload-preserves-the-daemons-shared-startup-budget

  // @use-case:daemon.configuration.configured-retention-trims-real-worker-output#unit-tests.a-negative-ceiling-refuses-daemon-startup
  @Test func `a negative ceiling refuses daemon startup`() async throws {
    let root = try TemporaryRoot()
    let stage = try DaemonStage(at: root.configuration)
    try writeConfiguration("live_bytes_per_source = -1", at: root.configuration)
    let records: any RecordStoring = FileRecordStore(root: root.url)
    let service = daemon(stage, recordsRoot: root.url, records: records)
    let running = Task { await service.run() }
    let departure = await running.value
    guard case let .refused(message, status) = departure else {
      Issue.record("negative retention unexpectedly started the daemon: \(departure)")
      return
    }
    #expect(status == 78)
    #expect(message.contains("retention.live_bytes_per_source"))
  }
  // @use-case:end daemon.configuration.configured-retention-trims-real-worker-output#unit-tests.a-negative-ceiling-refuses-daemon-startup
}

private extension ConfiguredRetentionTrimsRealWorkerOutputTests {
  /// True once the daemon has answered a wait on dispatch `number`, which it
  /// does once the record is complete: after the output was sealed.
  static func settled(_ number: Int, on session: MemorySession) async -> Bool {
    let request = "settled-\(number)"
    await session.ask(.wait(
      request: request,
      id: DaemonStage.id(number).value,
      milliseconds: 600_000,
    ))
    return await session.answer(for: request) != nil
  }

  func writeConfiguration(_ setting: String, at path: String) throws {
    try """
    schema = 1
    [cli.c]
    approval = "auto"
    executable = "/bin/c"
    args = ["{task}"]
    task_delivery = "argv"
    output = "raw"
    verdict = "exit_code"
    [retention]
    \(setting)
    """.write(toFile: path, atomically: true, encoding: .utf8)
  }

  func daemon(
    _ stage: DaemonStage, recordsRoot: URL, records: any RecordStoring,
  ) -> Daemon {
    Daemon(
      configurationPath: stage.configurationPath,
      recordsPath: recordsRoot.path,
      build: DaemonStage.build,
      executablePath: DaemonStage.ownPath,
      locking: stage.lock,
      detaching: stage.detacher,
      signals: stage.signals,
      accepting: stage.acceptor,
      configuration: ConfigurationFile(at: stage.configurationPath),
      records: records,
      launchers: nil,
      credentialFile: CredentialFile(besides: stage.configurationPath),
      clock: stage.clock,
      failures: MemoryFailureReporter(),
      spawner: MockPrintingSpawner(),
    )
  }
}
