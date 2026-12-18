import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Cwd belongs to the process, so real detachment runs in an exit-test child.
/// Suite serialization cannot protect other suites, and restoring cwd cannot
/// repair a Foundation Process that captured a temporary directory meanwhile.
@Suite("daemon.detachment.it-leaves-the-directory-it-was-started-in")
struct ItLeavesTheDirectoryItWasStartedInTests {
  // @use-case:daemon.detachment.it-leaves-the-directory-it-was-started-in#unit-tests.it-answers-where-it-is-now-and-that-is-not-where-it-was-started
  @Test(arguments: [
    "real",
    "fake",
  ])
  func `it answers where it is now, and that is not where it was started`(
    adopter: String,
  ) async {
    let original = FileManager.default.currentDirectoryPath
    await #expect(processExitsWith: .success) { [adopter] in
      let starting = try TemporaryRoot()
      let destination = try TemporaryRoot()
      try #require(chdir(starting.url.path) == 0)
      let detacher: any Detaching = adopter == "real"
        ? Detacher(leavingFor: destination.url.path)
        : MockRecordingDetacher(leavingFor: destination.url.path)

      let arrived = await detacher.leaveStartingDirectory()

      try #require(arrived == destination.url.path)
      try #require(arrived != starting.url.path)
    }
    #expect(FileManager.default.currentDirectoryPath == original)
  }

  // @use-case:end daemon.detachment.it-leaves-the-directory-it-was-started-in#unit-tests.it-answers-where-it-is-now-and-that-is-not-where-it-was-started

  // @use-case:daemon.detachment.it-leaves-the-directory-it-was-started-in#unit-tests.the-real-detacher-really-moves-and-the-directory-it-left-can-be-removed
  @Test func `the real detacher really moves, and the directory it left can be removed`() async {
    let original = FileManager.default.currentDirectoryPath
    await #expect(processExitsWith: .success) {
      let starting = try TemporaryRoot()
      let destination = try TemporaryRoot()
      try #require(chdir(starting.url.path) == 0)

      let arrived = Detacher(leavingFor: destination.url.path).leaveStartingDirectory()

      try #require(arrived == FileManager.default.currentDirectoryPath, "it is really there")
      try #require(arrived == destination.url.path)
      try #require(arrived != starting.url.path)
      try FileManager.default.removeItem(at: starting.url)
      // The child can still spawn after the directory it left has gone.
      let worker = try await ProcessSpawner().spawn(ProcessSpec(
        executable: "/bin/pwd",
        arguments: [],
        environment: [:],
      ))
      var output = Data()
      var ending: ProcessEvent?
      for await event in worker.events {
        if case let .output(.stdout, bytes) = event {
          output.append(bytes)
        }
        ending = event
      }
      try #require(ending == .exited(0))
      try #require(String(decoding: output, as: UTF8.self) == "\(arrived)\n")
    }
    #expect(FileManager.default.currentDirectoryPath == original)
  }

  // @use-case:end daemon.detachment.it-leaves-the-directory-it-was-started-in#unit-tests.the-real-detacher-really-moves-and-the-directory-it-left-can-be-removed

  // @use-case:daemon.detachment.it-leaves-the-directory-it-was-started-in#unit-tests.the-daemon-leaves-the-directory-it-was-started-in-exactly-once
  @Test func `the daemon leaves the directory it was started in, exactly once`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    #expect(await eventually { await stage.journal.noted("accept") })

    #expect(await stage.detacher.directoriesLeft == 1)
    await stage.stop(running)
  }
  // @use-case:end daemon.detachment.it-leaves-the-directory-it-was-started-in#unit-tests.the-daemon-leaves-the-directory-it-was-started-in-exactly-once
}
