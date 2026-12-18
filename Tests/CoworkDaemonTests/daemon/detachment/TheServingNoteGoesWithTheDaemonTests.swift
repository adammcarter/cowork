import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// The note saying which process is serving is only true while this daemon
/// holds the lock. Whenever it lets go — stopped, retired, or refused after
/// the note was written — the note goes with it, while the lock is still
/// held, so a successor's note is never the one removed.
@Suite("daemon.detachment.the-serving-note-goes-with-the-daemon", .timeLimit(.minutes(1)))
struct TheServingNoteGoesWithTheDaemonTests {
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case real
    case fake

    var testDescription: String {
      "\(self)"
    }
  }

  enum Refusal: CaseIterable, CustomTestStringConvertible {
    case configurationWillNotLoad
    case recordsCannotBeEnumerated
    case noteCannotBeWritten

    var testDescription: String {
      "\(self)"
    }
  }

  // @use-case:daemon.detachment.the-serving-note-goes-with-the-daemon#unit-tests.a-stopped-daemon-takes-its-note-back-before-the-lock-goes
  @Test func `a stopped daemon takes its note back before the lock goes`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    await stage.journal.reached("pid")
    #expect(FileManager.default.fileExists(atPath: stage.servingProcessPath))

    await stage.stop(running)

    #expect(FileManager.default.fileExists(atPath: stage.servingProcessPath) == false)
    #expect(await stage.journal.before("unpid", "unlock"))
  }

  // @use-case:end daemon.detachment.the-serving-note-goes-with-the-daemon#unit-tests.a-stopped-daemon-takes-its-note-back-before-the-lock-goes

  // @use-case:daemon.detachment.the-serving-note-goes-with-the-daemon#unit-tests.a-retired-daemon-takes-its-note-back-as-it-lets-the-way-in-go
  @Test func `a retired daemon takes its note back as it lets the way in go`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    await stage.journal.reached("accept")
    let session = await stage.attach(stage.hello())
    await session.greeted()

    await session.ask(.retireIfAlone(request: "r"))
    _ = await session.answer(for: "r")

    #expect(FileManager.default.fileExists(atPath: stage.servingProcessPath) == false)
    await session.hangUp()
    await stage.stop(running)
  }

  // @use-case:end daemon.detachment.the-serving-note-goes-with-the-daemon#unit-tests.a-retired-daemon-takes-its-note-back-as-it-lets-the-way-in-go

  // @use-case:daemon.detachment.the-serving-note-goes-with-the-daemon#unit-tests.a-refused-start-leaves-no-note
  @Test(arguments: Refusal.allCases)
  func `a start refused after the note was written leaves no note`(refusal: Refusal) async throws {
    let stage = try Self.stage(refusing: refusal)
    let rig = try DaemonRig(stage: stage, records: Self.records(for: refusal, in: stage))

    let (running, _) = rig.start()
    let departure = await running.value

    guard case let .refused(_, status) = departure else {
      Issue.record("expected a refused start, got \(departure)")
      return
    }
    #expect(status == Self.status(of: refusal))
    #expect(await stage.detacher.pidPaths == [stage.servingProcessPath])
    #expect(await stage.detacher.withdrawnPaths == [stage.servingProcessPath])
    #expect(FileManager.default.fileExists(atPath: stage.servingProcessPath) == false)
    #expect(await stage.journal.before("unpid", "unlock"))
  }

  // @use-case:end daemon.detachment.the-serving-note-goes-with-the-daemon#unit-tests.a-refused-start-leaves-no-note

  // @use-case:daemon.detachment.the-serving-note-goes-with-the-daemon#unit-tests.a-listener-failure-leaves-no-note
  @Test func `a way in that fails after startup leaves no note`() async throws {
    let stage = try DaemonStage()
    let address = try SocketAddress(forConfigurationAt: stage.configurationPath)
    let listener = MemoryListener()
    let rig = DaemonRig(stage: stage, accepting: SocketAcceptor(at: address, over: listener))
    let (running, _) = rig.start()
    await listener.waitUntilAccepting()

    await listener.failAccepting(with: .couldNotTakeTheAddress(
      address.path,
      reason: "fatal accept",
    ))
    _ = await running.value

    #expect(FileManager.default.fileExists(atPath: stage.servingProcessPath) == false)
  }

  // @use-case:end daemon.detachment.the-serving-note-goes-with-the-daemon#unit-tests.a-listener-failure-leaves-no-note

  // @use-case:daemon.detachment.the-serving-note-goes-with-the-daemon#unit-tests.losing-the-race-leaves-the-winners-note-as-it-was
  @Test func `losing the race leaves the winner's note as it was`() async throws {
    let stage = try DaemonStage()
    try Self.write("777\n", at: stage.servingProcessPath)
    await stage.lock.heldByALiveCowork(for: stage.configurationPath)

    #expect(await stage.daemon.run() == .alreadyServed)

    #expect(try String(contentsOfFile: stage.servingProcessPath, encoding: .utf8) == "777\n")
    #expect(await stage.detacher.withdrawnPaths.isEmpty)
  }

  // @use-case:end daemon.detachment.the-serving-note-goes-with-the-daemon#unit-tests.losing-the-race-leaves-the-winners-note-as-it-was

  // @use-case:daemon.detachment.the-serving-note-goes-with-the-daemon#unit-tests.only-a-note-naming-this-process-is-taken-back
  @Test(arguments: Adopter.allCases)
  func `only a note naming this process is taken back`(adopter: Adopter) async throws {
    let root = try TemporaryRoot()
    let path = root.url.appending(path: "run/cowork.pid").path(percentEncoded: false)
    let detaching = Self.detaching(adopter)
    _ = try await detaching.recordServingProcess(at: path)

    await detaching.withdrawServingProcess(at: path)

    #expect(FileManager.default.fileExists(atPath: path) == false)
  }

  // @use-case:end daemon.detachment.the-serving-note-goes-with-the-daemon#unit-tests.only-a-note-naming-this-process-is-taken-back

  // @use-case:daemon.detachment.the-serving-note-goes-with-the-daemon#unit-tests.a-note-naming-another-process-is-left-alone
  @Test(arguments: Adopter.allCases)
  func `a note naming another process is left exactly as it was`(adopter: Adopter) async throws {
    let root = try TemporaryRoot()
    let path = root.url.appending(path: "run/cowork.pid").path(percentEncoded: false)
    try Self.write("999999\n", at: path)

    await Self.detaching(adopter).withdrawServingProcess(at: path)

    #expect(try String(contentsOfFile: path, encoding: .utf8) == "999999\n")
  }

  // @use-case:end daemon.detachment.the-serving-note-goes-with-the-daemon#unit-tests.a-note-naming-another-process-is-left-alone

  // @use-case:daemon.detachment.the-serving-note-goes-with-the-daemon#unit-tests.a-note-already-gone-is-no-fault
  @Test(arguments: Adopter.allCases)
  func `a note already gone is no fault`(adopter: Adopter) async throws {
    let root = try TemporaryRoot()
    let path = root.url.appending(path: "run/cowork.pid").path(percentEncoded: false)

    await Self.detaching(adopter).withdrawServingProcess(at: path)

    #expect(FileManager.default.fileExists(atPath: path) == false)
  }
  // @use-case:end daemon.detachment.the-serving-note-goes-with-the-daemon#unit-tests.a-note-already-gone-is-no-fault
}

// MARK: - Helpers

private extension TheServingNoteGoesWithTheDaemonTests {
  static func detaching(_ adopter: Adopter) -> any Detaching {
    adopter == .real ? Detacher() : MockRecordingDetacher(serving: 31337)
  }

  static func stage(refusing refusal: Refusal) throws -> DaemonStage {
    switch refusal {
    case .configurationWillNotLoad:
      try DaemonStage(afterwards: .willNotLoad("line 1: `schema` is missing."))
    case .recordsCannotBeEnumerated:
      try DaemonStage()
    case .noteCannotBeWritten:
      try DaemonStage(refusingToDetach: .couldNotSayWhoIsServing(
        path: "run/config.toml.pid",
        reason: "a disk that says no",
      ))
    }
  }

  static func records(for refusal: Refusal, in stage: DaemonStage) throws -> (any RecordStoring)? {
    switch refusal {
    case .configurationWillNotLoad, .noteCannotBeWritten:
      return nil
    case .recordsCannotBeEnumerated:
      // A file where the dispatches directory should be: inheritance cannot read it.
      try Data("not a directory".utf8).write(to: stage.root.url.appending(path: "dispatches"))
      return FileRecordStore(root: stage.root.url)
    }
  }

  static func status(of refusal: Refusal) -> Int32 {
    switch refusal {
    case .configurationWillNotLoad: 78
    case .recordsCannotBeEnumerated, .noteCannotBeWritten: 74
    }
  }

  static func write(_ text: String, at path: String) throws {
    try FileManager.default.createDirectory(
      at: URL(filePath: path).deletingLastPathComponent(),
      withIntermediateDirectories: true,
    )
    try text.write(toFile: path, atomically: true, encoding: .utf8)
  }
}

private extension DaemonStage {
  var servingProcessPath: String {
    DaemonPaths(configuration: configurationPath).servingProcess
  }
}
