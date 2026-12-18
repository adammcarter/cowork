import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// What every `Detaching` adopter must write down, proven on the real detacher
/// and the fake alike — both write a real file, so the rule is proved on the
/// same bytes either way. It is how a person addresses THIS daemon rather than
/// every cowork on the machine, which killing by program name cannot do without
/// reaching somebody else's session.
@Suite("daemon.detachment.which-process-is-serving-is-written-down")
struct WhichProcessIsServingIsWrittenDownTests {
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case real
    case fake

    var testDescription: String {
      "\(self)"
    }
  }

  // @use-case:daemon.detachment.which-process-is-serving-is-written-down#unit-tests.the-file-holds-the-serving-process-and-nothing-else
  @Test(arguments: Adopter.allCases)
  func `the file holds the serving process and nothing else`(adopter: Adopter) async throws {
    let root = try TemporaryRoot()
    let path = root.url.appending(path: "run/cowork.pid").path(percentEncoded: false)

    let serving = try await Self.detaching(adopter).recordServingProcess(at: path)

    let written = try String(contentsOfFile: path, encoding: .utf8)
    #expect(Int32(written.trimmingCharacters(in: .whitespacesAndNewlines)) == serving)
    #expect(serving > 0)
    #expect(written.split(separator: "\n").count == 1, "one number, nothing else")
  }

  // @use-case:end daemon.detachment.which-process-is-serving-is-written-down#unit-tests.the-file-holds-the-serving-process-and-nothing-else

  // @use-case:daemon.detachment.which-process-is-serving-is-written-down#unit-tests.a-stale-pid-left-by-a-daemon-that-died-is-replaced-not-appended-to
  @Test(arguments: Adopter.allCases)
  func `a stale pid left by a daemon that died is replaced, not appended to`(
    adopter: Adopter,
  ) async throws {
    let root = try TemporaryRoot()
    let directory = root.url.appending(path: "run")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let path = directory.appending(path: "cowork.pid").path(percentEncoded: false)
    try "999999\n".write(toFile: path, atomically: true, encoding: .utf8)

    let serving = try await Self.detaching(adopter).recordServingProcess(at: path)

    let written = try String(contentsOfFile: path, encoding: .utf8)
    #expect(written.contains("999999") == false)
    #expect(Int32(written.trimmingCharacters(in: .whitespacesAndNewlines)) == serving)
  }

  // @use-case:end daemon.detachment.which-process-is-serving-is-written-down#unit-tests.a-stale-pid-left-by-a-daemon-that-died-is-replaced-not-appended-to

  // @use-case:daemon.detachment.which-process-is-serving-is-written-down#unit-tests.a-path-that-cannot-be-written-is-refused-by-path
  @Test(arguments: Adopter.allCases)
  func `a path that cannot be written is refused by path`(adopter: Adopter) async throws {
    let root = try TemporaryRoot()
    // A file where a directory would have to be: the write cannot succeed.
    let blocking = root.url.appending(path: "run").path(percentEncoded: false)
    try "not a directory".write(toFile: blocking, atomically: true, encoding: .utf8)
    let path = root.url.appending(path: "run/cowork.pid").path(percentEncoded: false)

    await #expect(throws: DetachRefusal.self) {
      _ = try await Self.detaching(adopter).recordServingProcess(at: path)
    }
  }

  // @use-case:end daemon.detachment.which-process-is-serving-is-written-down#unit-tests.a-path-that-cannot-be-written-is-refused-by-path

  // @use-case:daemon.detachment.which-process-is-serving-is-written-down#unit-tests.the-daemon-says-who-is-serving-beside-its-configuration-after-winning-the-lock
  @Test func `the daemon says who is serving beside its configuration, after winning the lock`()
    async throws
  {
    let stage = try DaemonStage()
    let expected = DaemonPaths(configuration: stage.configurationPath).servingProcess
    let running = stage.start()
    #expect(await eventually { await stage.journal.noted("pid") })

    #expect(await stage.detacher.pidPaths == [expected])
    #expect(await stage.journal.before("lock", "pid"))
    #expect(FileManager.default.fileExists(atPath: expected))
    await stage.stop(running)
  }
  // @use-case:end daemon.detachment.which-process-is-serving-is-written-down#unit-tests.the-daemon-says-who-is-serving-beside-its-configuration-after-winning-the-lock
}

// MARK: - Helpers

private extension WhichProcessIsServingIsWrittenDownTests {
  static func detaching(_ adopter: Adopter) -> any Detaching {
    adopter == .real ? Detacher() : MockRecordingDetacher(serving: 31337)
  }
}
