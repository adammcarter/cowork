import CoworkRecords
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("registry.cross-process.session-reader-observes-durable-completion")
struct SessionReaderObservesDurableCompletionTests {
  // @use-case:registry.cross-process.session-reader-observes-durable-completion#unit-tests.separate-reader
  @Test(arguments: [
    false,
    true,
  ]) func `separate reader`(_ damaged: Bool) async throws {
    try await prove(count: 1, damaged: damaged)
  }

  // @use-case:end registry.cross-process.session-reader-observes-durable-completion#unit-tests.separate-reader

  // @use-case:registry.cross-process.session-reader-observes-durable-completion#unit-tests.multiple-processes
  @Test(.soak) func `multiple processes`() async throws {
    try await prove(count: 8)
  }
  // @use-case:end registry.cross-process.session-reader-observes-durable-completion#unit-tests.multiple-processes
}

private extension SessionReaderObservesDurableCompletionTests {
  func prove(count: Int, damaged: Bool = false) async throws {
    let binary = try #require(
      PackageRoot.product("RegistryProbe"),
      "A real session-process probe must be built",
    )
    let stage = try DaemonStage()
    let root = stage.root.url.appending(path: "records")
    let records = FileRecordStore(root: root)
    let output = FileOutputStore(root: root)
    let held = MockInterruptedStorage(records: records, output: output)
    let address = try SocketAddress(forConfigurationAt: stage.configurationPath)
    let rig = makeRig(stage: stage, root: root, held: held, address: address)
    let (task, _) = rig.start()
    #expect(await eventually { FileManager.default.fileExists(atPath: address.path) })
    let children = try await launchReaders(
      binary: binary,
      count: count,
      stage: stage,
      root: root,
      address: address,
    )
    #expect(await eventually { await rig.daemon.waits.parkedCount == count })
    await held.cut.hold("beforeSeal")
    await stage.finish(0)
    #expect(await eventually { await held.cut.isHolding })
    try await inspectIntermediate(count: count, stage: stage)
    await held.cut.release()
    try await assertCompleted(count: count, stage: stage, records: records)
    #expect(await eventually { await rig.daemon.attachments.liveCount == 0 })
    try await assertLater(
      count: count,
      damaged: damaged,
      stage: stage,
      records: records,
      root: root,
    )
    for child in children {
      #expect(child.pid != getpid())
      var ending: Int32?
      for await event in child.events {
        if case let .exited(code) = event {
          ending = code
        }
      }
      #expect(ending == 0)
    }
    await rig.stop(task)
  }

  func launchReaders(
    binary: String,
    count: Int,
    stage: DaemonStage,
    root: URL,
    address: SocketAddress,
  ) async throws -> [any ProcessHandle] {
    let hello = stage.root.url.appending(path: "hello.json")
    try Data(WireCoder().encode(stage.hello(recordsPath: root.path))).write(to: hello)
    // Start through the real socket in each probe; only the first probe launches.
    let request = stage.root.url.appending(path: "start.json")
    try Data(WireCoder().encode(SessionAsk.start(stage.request(1), row: "c"))).write(to: request)
    var children: [any ProcessHandle] = []
    for index in 0 ..< count {
      let prefix = stage.root.url.appending(path: "probe-\(index)").path
      let process = try await ProcessSpawner().spawn(ProcessSpec(
        executable: URL(filePath: binary).path,
        arguments: [
          address.path,
          hello.path,
          request.path,
          DaemonStage.id(1).value,
          prefix,
          index == 0 ? "start" :
            "read",
        ],
        environment: [:],
      ))
      children.append(process)
      #expect(await eventually { FileManager.default.fileExists(atPath: prefix + ".before") })
      let before = try JSONDecoder().decode(
        Record.self,
        from: Data(contentsOf: URL(filePath: prefix + ".before")),
      )
      #expect(before.ending == nil)
      #expect(before.completion == nil)
    }
    return children
  }

  func inspectIntermediate(count: Int, stage: DaemonStage) async throws {
    for index in 0 ..< count {
      let prefix = stage.root.url.appending(path: "probe-\(index)").path
      FileManager.default.createFile(atPath: prefix + ".inspect", contents: Data())
      #expect(await eventually { FileManager.default.fileExists(atPath: prefix + ".intermediate") })
      let intermediate = try JSONDecoder().decode(
        Record.self,
        from: Data(contentsOf: URL(filePath: prefix + ".intermediate")),
      )
      #expect(intermediate.ending != nil)
      #expect(intermediate.completion == nil)
      #expect(!FileManager.default.fileExists(atPath: prefix + ".after"))
    }
  }

  func assertCompleted(count: Int, stage: DaemonStage, records: FileRecordStore) async throws {
    for index in 0 ..< count {
      let prefix = stage.root.url.appending(path: "probe-\(index)").path
      #expect(await eventually { FileManager.default.fileExists(atPath: prefix + ".after") })
      let after = try JSONDecoder().decode(
        Record.self,
        from: Data(contentsOf: URL(filePath: prefix + ".after")),
      )
      #expect(after.completion != nil)
      #expect(try await after == (records.read(DaemonStage.id(1))))
    }
  }

  func assertLater(
    count: Int,
    damaged: Bool,
    stage: DaemonStage,
    records: FileRecordStore,
    root: URL,
  ) async throws {
    if damaged {
      let path = root.appending(path: "dispatches/\(DaemonStage.id(1).value)/record.json")
      try Data("broken record".utf8).write(to: path)
    } else {
      try await records.remove(DaemonStage.id(1))
    }
    for index in 0 ..< count {
      let prefix = stage.root.url.appending(path: "probe-\(index)").path
      FileManager.default.createFile(atPath: prefix + ".reread", contents: Data())
      #expect(await eventually { FileManager.default.fileExists(atPath: prefix + ".later") })
      let later = try String(contentsOfFile: prefix + ".later", encoding: .utf8)
      #expect(damaged ? later.hasPrefix("unreadable:") : later == "null")
    }
  }

  func makeRig(
    stage: DaemonStage,
    root: URL,
    held: MockInterruptedStorage,
    address: SocketAddress,
  ) -> DaemonRig {
    let acceptor = SocketAcceptor(at: address, over: UnixListener())
    return DaemonRig(
      stage: stage,
      recordsPath: root.path,
      records: held,
      output: held,
      accepting: acceptor,
      launchers: LauncherFactory(
        records: held,
        output: held,
        spawner: stage.spawner,
        coworkExecutable: DaemonStage
          .ownPath,
      ),
    )
  }
}
