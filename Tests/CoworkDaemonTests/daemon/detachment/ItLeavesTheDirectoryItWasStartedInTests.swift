import CoworkDaemon
import Testing
import TestSupport
@testable import CoworkTransport

/// The working directory belongs to the whole test runner, so the real
/// detacher is handed a working directory of its own here and nothing moves
/// the runner's. That the kernel's chdir really lets the starting directory be
/// removed is the operating system's part; no journey under scripts/tests
/// proves it yet.
@Suite("daemon.detachment.it-leaves-the-directory-it-was-started-in", .timeLimit(.minutes(1)))
struct ItLeavesTheDirectoryItWasStartedInTests {
  // @use-case:daemon.detachment.it-leaves-the-directory-it-was-started-in#unit-tests.it-answers-where-it-is-now-and-that-is-not-where-it-was-started
  @Test(arguments: [
    "real",
    "fake",
  ])
  func `it answers where it is now, and that is not where it was started`(
    adopter: String,
  ) async {
    let directory = MockWorkingDirectory(at: Self.starting)
    let detacher: any Detaching = adopter == "real"
      ? Self.detacher(over: directory)
      : MockRecordingDetacher(leavingFor: Self.destination)

    let arrived = await detacher.leaveStartingDirectory()

    #expect(arrived == Self.destination)
    #expect(arrived != Self.starting)
  }

  // @use-case:end daemon.detachment.it-leaves-the-directory-it-was-started-in#unit-tests.it-answers-where-it-is-now-and-that-is-not-where-it-was-started

  // @use-case:daemon.detachment.it-leaves-the-directory-it-was-started-in#unit-tests.the-real-detacher-really-moves-and-the-directory-it-left-can-be-removed
  @Test(arguments: [false, true])
  func `the real detacher really moves, and answers where it really is`(refused: Bool) {
    let directory = MockWorkingDirectory(at: Self.starting, refusesToMove: refused)

    let arrived = Self.detacher(over: directory).leaveStartingDirectory()

    // The answer is read back from the directory after the move, never assumed
    // from where it meant to go: a refused move is reported as no move.
    #expect(arrived == directory.current, "it is really there")
    #expect(directory.current == (refused ? Self.starting : Self.destination))
  }

  // @use-case:end daemon.detachment.it-leaves-the-directory-it-was-started-in#unit-tests.the-real-detacher-really-moves-and-the-directory-it-left-can-be-removed

  // @use-case:daemon.detachment.it-leaves-the-directory-it-was-started-in#unit-tests.the-daemon-leaves-the-directory-it-was-started-in-exactly-once
  @Test func `the daemon leaves the directory it was started in, exactly once`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    await stage.journal.reached("accept")

    #expect(await stage.detacher.directoriesLeft == 1)
    await stage.stop(running)
  }
  // @use-case:end daemon.detachment.it-leaves-the-directory-it-was-started-in#unit-tests.the-daemon-leaves-the-directory-it-was-started-in-exactly-once
}

private extension ItLeavesTheDirectoryItWasStartedInTests {
  static let starting = "/worktrees/some-project"
  static let destination = "/"

  /// The real detacher, moving `directory` rather than the test runner's own.
  static func detacher(over directory: MockWorkingDirectory) -> Detacher {
    Detacher(
      leavingFor: destination,
      changeDirectory: { directory.change(to: $0) },
      currentDirectory: { directory.current },
    )
  }
}
