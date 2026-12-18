import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Losing is what whoever started this cowork wanted: somebody is already
/// serving. There is nothing to print and nothing to exit non-zero over.
@Suite("daemon.singleness.losing-the-race-is-success")
struct LosingTheRaceIsSuccessTests {
  // @use-case:daemon.singleness.losing-the-race-is-success#unit-tests.a-lock-somebody-else-holds-departs-as-already-served
  @Test func `a lock somebody else holds departs as already served`() async throws {
    let stage = try DaemonStage()
    await stage.lock.heldByALiveCowork(for: stage.configurationPath)

    let departure = await stage.daemon.run()

    #expect(departure == .alreadyServed)
    if case .refused = departure {
      Issue.record("losing the race must not be a refusal")
    }
  }

  // @use-case:end daemon.singleness.losing-the-race-is-success#unit-tests.a-lock-somebody-else-holds-departs-as-already-served

  // @use-case:daemon.singleness.losing-the-race-is-success#unit-tests.losing-detaches-nothing-says-nothing-is-serving-and-accepts-nobody
  @Test func `losing detaches nothing, says nothing is serving and accepts nobody`() async throws {
    let stage = try DaemonStage()
    await stage.lock.heldByALiveCowork(for: stage.configurationPath)

    _ = await stage.daemon.run()

    #expect(await stage.detacher.sessionsTaken == 0)
    #expect(await stage.detacher.directoriesLeft == 0)
    #expect(await stage.detacher.pidPaths.isEmpty)
    #expect(await stage.acceptor.refusedAfterRelease == 0)
    #expect(await stage.journal.noted("accept") == false)
    #expect(FileManager.default.fileExists(atPath: stage.servingProcessPath) == false)
  }

  // @use-case:end daemon.singleness.losing-the-race-is-success#unit-tests.losing-detaches-nothing-says-nothing-is-serving-and-accepts-nobody

  // @use-case:daemon.singleness.losing-the-race-is-success#unit-tests.of-twenty-coworks-racing-for-one-real-lock-exactly-one-holds-it
  @Test func `of twenty coworks racing for one real lock exactly one holds it`() async throws {
    let root = try TemporaryRoot()
    let path = root.url.appending(path: "config.toml").path(percentEncoded: false)
    let lock = FileLock()

    let held = await withTaskGroup(of: (any LockHolding)?.self) { group in
      for _ in 0 ..< 20 {
        group.addTask { try? lock.take(for: path) }
      }
      var taken: [any LockHolding] = []
      for await one in group {
        if let one {
          taken.append(one)
        }
      }
      return taken
    }

    #expect(held.count == 1, "twenty racing, one serving")
    for holding in held {
      await holding.release()
    }
  }
  // @use-case:end daemon.singleness.losing-the-race-is-success#unit-tests.of-twenty-coworks-racing-for-one-real-lock-exactly-one-holds-it
}

// MARK: - Helpers

private extension DaemonStage {
  var servingProcessPath: String {
    DaemonPaths(configuration: configurationPath).servingProcess
  }
}
