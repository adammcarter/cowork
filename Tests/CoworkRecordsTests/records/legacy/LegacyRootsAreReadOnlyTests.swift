import CoworkCLI
import CoworkDaemon
import CoworkRecords
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("records.legacy.legacy-roots-are-read-only", .timeLimit(.minutes(1)))
struct LegacyRootsAreReadOnlyTests {
  // @use-case:records.legacy.legacy-roots-are-read-only#unit-tests.a-history-identifier-never-grants-a-native-worker-identity
  @Test func `a history identifier never grants a native worker identity`() {
    #expect(DispatchID.native(LegacyRecordsFixture.id) == nil)
    #expect(DispatchID.native(DaemonStage.id(1).value) == DaemonStage.id(1))
    #expect(DispatchID(LegacyRecordsFixture.id) != nil)
  }

  // @use-case:end records.legacy.legacy-roots-are-read-only#unit-tests.a-history-identifier-never-grants-a-native-worker-identity

  // @use-case:records.legacy.legacy-roots-are-read-only#unit-tests.cli-refusal-names-the-separate-root-action-and-exits-through-74
  @Test func `CLI refusal names the separate root action and exits through 74`() throws {
    let fixture = try LegacyRecordsFixture()
    do {
      try BinaryPaths.requireWritableRecords(fixture.root.url.path)
      Issue.record("legacy CLI root admitted")
    } catch let failure as BinaryFailure {
      #expect(failure.status == 74)
      #expect(failure.message.contains("legacy root"))
      #expect(failure.message.contains("--records"))
    }
  }

  // @use-case:end records.legacy.legacy-roots-are-read-only#unit-tests.cli-refusal-names-the-separate-root-action-and-exits-through-74

  // @use-case:records.legacy.legacy-roots-are-read-only#unit-tests.legacy-mutation-routes-refuse-without-changing-any-files
  @Test(arguments: ["end", "complete", "fault", "continue", "process", "remove", "output"])
  func `legacy mutation routes refuse without changing any files`(_ operation: String)
    async throws
  {
    let fixture = try LegacyRecordsFixture()
    let id = try #require(DispatchID(LegacyRecordsFixture.id))
    let path = fixture.root.url.appending(path: "\(id.value)/record.json")
    let before = try Data(contentsOf: path)
    let store: any RecordStoring = FileRecordStore(root: fixture.root.url)
    await #expect(throws: (any Error).self) {
      switch operation {
      case "end": try await store.end(id, with: Ending(state: .cancelled, at: Date()))
      case "complete": try await store.complete(
          id,
          with: Completion(at: Date(), processObserved: true),
        )
      case "fault": try await store.fault(id, because: "never write")
      case "continue": try await store.continueWith("new", for: id)
      case "process": try await store.recordProcess(999_999, for: id)
      case "remove": try await store.remove(id)
      default: try await FileOutputStore(root: fixture.root.url).append(Data(), to: .stdout, of: id)
      }
    }
    #expect(try Data(contentsOf: path) == before)
    #expect(try FileManager.default
      .contentsOfDirectory(atPath: fixture.root.url.path) == [id.value])
  }

  // @use-case:end records.legacy.legacy-roots-are-read-only#unit-tests.legacy-mutation-routes-refuse-without-changing-any-files

  // @use-case:records.legacy.legacy-roots-are-read-only#unit-tests.daemon-refuses-legacy-root-before-taking-locks-or-detaching
  @Test func `daemon refuses legacy root before taking locks or detaching`() async throws {
    let fixture = try LegacyRecordsFixture()
    let stage = try DaemonStage()
    let rig = DaemonRig(
      stage: stage,
      recordsPath: fixture.root.url.path,
      records: FileRecordStore(root: fixture.root.url),
      output: FileOutputStore(root: fixture.root.url),
    )
    let (running, departed) = rig.start()
    #expect(await departed.until { $0.hasGone })
    await rig.stop(running)
    if case let .refused(message, status) = await running.value {
      #expect(status == 74)
      #expect(message.contains("legacy root"))
      #expect(message.contains("separate"))
    } else {
      Issue.record("legacy root was admitted")
    }
    #expect(await stage.journal.noted("detach") == false)
  }

  // @use-case:end records.legacy.legacy-roots-are-read-only#unit-tests.daemon-refuses-legacy-root-before-taking-locks-or-detaching

  // @use-case:records.legacy.legacy-roots-are-read-only#unit-tests.native-create-refuses-a-legacy-root-without-creating-nested-directories
  @Test func `native create refuses a legacy root without creating nested directories`(
  ) async throws {
    let fixture = try LegacyRecordsFixture()
    let store: any RecordStoring = FileRecordStore(root: fixture.root.url)
    let record = Record(
      id: DaemonStage.id(1),
      backend: "c",
      intent: "new",
      origin: Origin(session: "s"),
      startedAt: Date(),
    )
    await #expect(throws: (any Error).self) { try await store.create(record) }
    #expect(!FileManager.default
      .fileExists(atPath: fixture.root.url.appending(path: "dispatches").path))
    #expect(!FileManager.default
      .fileExists(atPath: fixture.root.url.appending(path: ".transactions").path))
  }

  // @use-case:end records.legacy.legacy-roots-are-read-only#unit-tests.native-create-refuses-a-legacy-root-without-creating-nested-directories

  // @use-case:records.legacy.legacy-roots-are-read-only#unit-tests.uuids-parse-for-history-but-cannot-be-created-as-native-records
  @Test func `UUIDs parse for history but cannot be created as native records`() async throws {
    let root = try TemporaryRoot()
    let id = try #require(DispatchID(LegacyRecordsFixture.id))
    let record = Record(
      id: id,
      backend: "c",
      intent: "legacy",
      origin: Origin(session: "s"),
      startedAt: Date(),
    )
    await #expect(throws: (any Error).self) {
      try await FileRecordStore(root: root.url).create(record)
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.url.path).isEmpty)
  }

  // @use-case:end records.legacy.legacy-roots-are-read-only#unit-tests.uuids-parse-for-history-but-cannot-be-created-as-native-records

  // @use-case:records.legacy.legacy-roots-are-read-only#unit-tests.hostile-legacy-spellings-stay-invalid
  @Test(arguments: ["../record", "d_12345678-1234-4321-ABCD-123456789ABZ", "d_../../../../record"])
  func `hostile legacy spellings stay invalid`(_ value: String) {
    #expect(DispatchID(value) == nil)
  }
  // @use-case:end records.legacy.legacy-roots-are-read-only#unit-tests.hostile-legacy-spellings-stay-invalid
}
