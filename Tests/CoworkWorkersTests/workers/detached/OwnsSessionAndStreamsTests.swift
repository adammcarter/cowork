import CoworkRecords
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport

@Suite("workers.detached.owns-session-and-streams")
struct OwnsSessionAndStreamsTests {
  // @use-case:workers.detached.owns-session-and-streams#unit-tests.session-and-file-stdin-survive-independently
  @Test func `session and file stdin survive independently`() async throws {
    let stage = try DetachedStage(script: "/bin/sleep 0.4; /bin/cat; printf err >&2")
    let handle = try await stage.launch()
    let pid = try #require(try await stage.records.read(stage.id)?.pid)
    #expect(getsid(pid) == pid)
    #expect(getpgid(pid) == pid)
    #expect(FileManager.default.fileExists(atPath: stage.stream("stdout").path))
    #expect(try await handle.settled().state == .succeeded)
    #expect(try await stage.output.read(.stdout, of: stage.id)
      .bytes == Data(DenialRule.ahead(of: "task 雪\n$(not code)").utf8))
    #expect(try await stage.output.read(.stderr, of: stage.id).bytes == Data("err".utf8))
  }

  // @use-case:end workers.detached.owns-session-and-streams#unit-tests.session-and-file-stdin-survive-independently

  // @use-case:workers.detached.owns-session-and-streams#unit-tests.empty-task-retains-the-admission-refusal
  @Test func `empty task retains the admission refusal`() async throws {
    let stage = try DetachedStage(script: "/bin/cat; printf done")
    await #expect(throws: LaunchRefusal.invocation(.emptyTask)) {
      _ = try await stage.launch(task: "")
    }
  }

  // @use-case:end workers.detached.owns-session-and-streams#unit-tests.empty-task-retains-the-admission-refusal

  // @use-case:workers.detached.owns-session-and-streams#unit-tests.independent-sessions
  @Test(.soak) func `independent sessions`() async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0 ..< 12 {
        group.addTask { try await self.`session and file stdin survive independently`() }
      }
      try await group.waitForAll()
    }
  }
  // @use-case:end workers.detached.owns-session-and-streams#unit-tests.independent-sessions
}
