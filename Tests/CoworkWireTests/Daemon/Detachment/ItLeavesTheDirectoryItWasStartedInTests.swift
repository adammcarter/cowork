//: @use-case:daemon.detachment.it_leaves_the_directory_it_was_started_in
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkWire

/// The daemon's own working directory means nothing here — every session states
/// its own — and holding a directory open keeps a worktree from being removed
/// under it.
///
/// Serialised, because the real adopter really does move this process: a
/// directory is per-process, not per-test, and a suite running beside one that
/// has moved is a suite that fails on a Tuesday.
@Suite("daemon.detachment.it_leaves_the_directory_it_was_started_in", .serialized)
struct ItLeavesTheDirectoryItWasStartedInTests {
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case real
    case fake

    var testDescription: String {
      "\(self)"
    }
  }

  @Test(arguments: Adopter.allCases)
  func `it answers where it is now, and that is not where it was started`(
    adopter: Adopter,
  ) async throws {
    let starting = try TemporaryRoot()
    let destination = try TemporaryRoot()
    let stage = Stage(adopter, leavingFor: Self.plain(destination))

    let arrived = await stage.leaveStartingDirectory()

    #expect(arrived == Self.plain(destination))
    #expect(arrived != Self.plain(starting))
  }

  @Test func `the real detacher really moves, and the directory it left can be removed`()
    throws
  {
    let starting = try TemporaryRoot()
    let destination = try TemporaryRoot()
    let cameFrom = FileManager.default.currentDirectoryPath
    defer { _ = chdir(cameFrom) }
    _ = chdir(Self.plain(starting))

    let arrived = Detacher(leavingFor: Self.plain(destination)).leaveStartingDirectory()

    #expect(arrived == FileManager.default.currentDirectoryPath, "it is really there")
    #expect(arrived != Self.plain(starting))
    // The whole point: whatever the daemon was started in can now go.
    #expect(throws: Never.self) {
      try FileManager.default.removeItem(at: starting.url)
    }
  }

  @Test func `the daemon leaves the directory it was started in, exactly once`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    #expect(await eventually { await stage.journal.noted("accept") })

    #expect(await stage.detacher.directoriesLeft == 1)
    await stage.stop(running)
  }
}

// MARK: - Helpers

private extension ItLeavesTheDirectoryItWasStartedInTests {
  /// A directory spelled the way `getcwd` spells it: no trailing separator.
  static func plain(_ root: TemporaryRoot) -> String {
    let path = root.url.path(percentEncoded: false)
    return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
  }

  struct Stage {
    private let adopter: Adopter
    private let destination: String

    init(_ adopter: Adopter, leavingFor destination: String) {
      self.adopter = adopter
      self.destination = destination
    }

    func leaveStartingDirectory() async -> String {
      switch adopter {
      case .real:
        let cameFrom = FileManager.default.currentDirectoryPath
        defer { _ = chdir(cameFrom) }
        return Detacher(leavingFor: destination).leaveStartingDirectory()
      case .fake:
        return await RecordingDetacher(leavingFor: destination).leaveStartingDirectory()
      }
    }
  }
}

//: @use-case:end daemon.detachment.it_leaves_the_directory_it_was_started_in
