import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("records.store.record-updates-exclude-other-processes")
struct RecordUpdatesExcludeOtherProcessesTests {
  // @use-case:records.store.record-updates-exclude-other-processes#unit-tests.a-second-process-owns-exclusion-during-record-updates
  @Test(arguments: [
    "ending",
    "continuation",
    "pid",
  ])
  func `a second process owns exclusion during record updates`(mutation: String) async throws {
    let root = try TemporaryRoot()
    let id = WaitStage.mint()
    let store: any RecordStoring = FileRecordStore(root: root.url)
    try await store.create(WaitStage.record(id))
    let lockDirectory = root.url.appending(path: "dispatches/.locks")
    try FileManager.default.createDirectory(at: lockDirectory, withIntermediateDirectories: true)
    let helper = Process()
    helper.currentDirectoryURL = root.url
    helper.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    helper.arguments = ["-c", Self.holder, root.url.path, id.value]
    try helper.run()
    defer {
      if helper.isRunning {
        helper.terminate()
      }
    }
    let held = root.url.appending(path: "held")
    #expect(await eventually { FileManager.default.fileExists(atPath: held.path) })
    let done = Observed<Bool>()
    let competitor: any RecordStoring = FileRecordStore(root: root.url)
    let update = Task {
      if mutation == "continuation" {
        try? await competitor.continueWith("next", for: id)
      } else if mutation == "pid" {
        await #expect(throws: RecordStoreFailure.alreadyEnded(id)) {
          try await competitor.recordProcess(123, for: id)
        }
      } else {
        try? await competitor.end(id, with: Ending(state: .succeeded, at: Date()))
      }
      await done.put(true)
    }
    try await Task.sleep(for: .milliseconds(100))
    #expect(
      await done.value == nil,
      "record update must wait for the OS lock held by another process",
    )
    try Data().write(to: root.url.appending(path: "release"))
    #expect(await eventually { !helper.isRunning })
    await update.value
    #expect(helper.terminationStatus == 0)
    #expect(try await store.read(id)?.ending?.reason == "external ending")
    if mutation == "continuation" {
      #expect(try await store.read(id)?.continuation == "next")
    }
  }

  // @use-case:end records.store.record-updates-exclude-other-processes#unit-tests.a-second-process-owns-exclusion-during-record-updates

  // @use-case:records.store.record-updates-exclude-other-processes#unit-tests.an-ended-record-refuses-a-pid-without-rewriting-it
  @Test func `an ended record refuses a pid without rewriting it`() async throws {
    let root = try TemporaryRoot()
    let id = WaitStage.mint()
    let store: any RecordStoring = FileRecordStore(root: root.url)
    try await store.create(WaitStage.record(id))
    try await store.end(id, with: Ending(state: .succeeded, at: Date()))
    let before = try await store.read(id)
    await #expect(throws: RecordStoreFailure.alreadyEnded(id)) {
      try await store.recordProcess(123, for: id)
    }
    #expect(try await store.read(id) == before)
  }

  // @use-case:end records.store.record-updates-exclude-other-processes#unit-tests.an-ended-record-refuses-a-pid-without-rewriting-it

  // @use-case:records.store.record-updates-exclude-other-processes#unit-tests.two-independent-stores-accept-exactly-one-competing-ending
  @Test func `two independent stores accept exactly one competing ending`() async throws {
    let root = try TemporaryRoot()
    let id = WaitStage.mint()
    let first: any RecordStoring = FileRecordStore(root: root.url)
    let second: any RecordStoring = FileRecordStore(root: root.url)
    try await first.create(WaitStage.record(id))
    let accepted = await withTaskGroup(of: Bool.self) { group in
      for store in [first, second] {
        group.addTask {
          do {
            try await store.end(id, with: Ending(state: .succeeded, at: Date()))
            return true
          } catch { return false }
        }
      }
      var count = 0
      for await success in group where success {
        count += 1
      }
      return count
    }
    #expect(accepted == 1)
  }
  // @use-case:end records.store.record-updates-exclude-other-processes#unit-tests.two-independent-stores-accept-exactly-one-competing-ending
}

private extension RecordUpdatesExcludeOtherProcessesTests {
  static let holder = """
  import fcntl, json, os, pathlib, sys, time
  root = pathlib.Path(sys.argv[1]); ident = sys.argv[2]
  with open(root / 'dispatches' / '.locks' / (ident + '.lock'), 'a') as lock:
      fcntl.flock(lock, fcntl.LOCK_EX)
      (root / 'held').touch()
      until = time.monotonic() + 10
      while not (root / 'release').exists():
          if time.monotonic() > until: raise RuntimeError('test did not release lock')
          time.sleep(0.005)
      path = root / 'dispatches' / ident / 'record.json'
      record = json.loads(path.read_text())
      record['ending'] = {
          'state': 'failed', 'at': '2024-08-30T06:40:00Z', 'reason': 'external ending'
      }
      temp = path.with_suffix('.pending')
      temp.write_text(json.dumps(record)); os.replace(temp, path)
  """
}
