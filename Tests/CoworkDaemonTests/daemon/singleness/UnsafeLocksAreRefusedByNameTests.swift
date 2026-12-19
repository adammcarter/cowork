import CoworkContract
import CoworkFiles
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkRecords
@testable import CoworkTransport

@Suite("daemon.singleness.unsafe-locks-are-refused-by-name", .timeLimit(.minutes(1)))
struct UnsafeLocksAreRefusedByNameTests {
  // @use-case:daemon.singleness.unsafe-locks-are-refused-by-name#unit-tests.unsafe-locks-refuse-by-path-and-rule
  @Test(arguments: ["serving", "record"], ["fifo", "symlink", "parent-mode", "parent-owner"])
  func `unsafe locks refuse by path and rule`(kind: String, fault: String) async throws {
    let root = try TemporaryRoot()
    let id = RecordStage.mint()
    let path = kind == "serving" ? DaemonPaths(configuration: root.configuration).lock : root.url
      .appending(path: "dispatches/.locks/\(id.value).lock").path
    let parent = URL(filePath: path).deletingLastPathComponent()
    try FileManager.default.createDirectory(
      at: parent,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700],
    )
    var inspecting: any FileStatusReading = KernelFileStatus()
    switch fault {
    case "fifo": #expect(mkfifo(path, 0o600) == 0)
    case "symlink":
      let victim = root.url.appending(path: "victim")
      try Data().write(to: victim)
      try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: victim.path)
    case "parent-mode": #expect(chmod(parent.path, 0o755) == 0)
    default: inspecting = try MockForeignFileStatus(at: parent.path)
    }
    let reason = await refusal(kind, root: root, id: id, inspecting: inspecting)
    #expect(reason?.contains(fault.hasPrefix("parent") ? parent.path : path) == true)
    #expect(reason?.contains("alreadyServed") == false)
    if fault == "fifo" {
      #expect(reason?.contains("regular") == true)
    }
    if fault == "parent-owner" {
      #expect(reason?.contains("owned") == true)
    }
    if fault == "parent-mode" {
      #expect(reason?.contains("0700") == true)
    }
  }

  // @use-case:end daemon.singleness.unsafe-locks-are-refused-by-name#unit-tests.unsafe-locks-refuse-by-path-and-rule

  // @use-case:daemon.singleness.unsafe-locks-are-refused-by-name#unit-tests.flock-errors-other-than-contention-are-named-refusals
  @Test(arguments: ["serving", "record"], [EIO, EBADF, ENOLCK, EINTR])
  func `flock errors other than contention are named refusals`(
    kind: String,
    code: Int32,
  ) async throws {
    let root = try TemporaryRoot()
    let id = RecordStage.mint()
    let reason = await refusal(kind, root: root, id: id, attempting: MockRefusedLockAttempt(code))
    #expect(reason?.contains("errno \(code)") == true)
    #expect(reason?.contains(".lock") == true)
    #expect(reason?.contains("alreadyServed") == false)
  }
  // @use-case:end daemon.singleness.unsafe-locks-are-refused-by-name#unit-tests.flock-errors-other-than-contention-are-named-refusals
}

private extension UnsafeLocksAreRefusedByNameTests {
  func refusal(
    _ kind: String,
    root: TemporaryRoot,
    id: DispatchID,
    attempting: any LockAttempting = KernelLockAttempt(),
    inspecting: any FileStatusReading = KernelFileStatus(),
  ) async -> String? {
    do {
      if kind == "serving" {
        let held = try FileLock(attempting: attempting, inspecting: inspecting)
          .take(for: root.configuration)
        await held.release()
      } else {
        let held = try await FileDispatchExclusion(
          root: root.url,
          attempting: attempting,
          inspecting: inspecting,
          clock: ManualClock(),
        ).take(id)
        held.release()
      }
      return nil
    } catch { return String(describing: error) }
  }
}
