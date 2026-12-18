import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport

@Suite("workers.process.an-exit-ends-the-process-group")
struct AnExitEndsTheProcessGroupTests {
  // @use-case:workers.process.an-exit-ends-the-process-group#unit-tests.natural-settlement-kills-surviving-group-members
  @Test(arguments: [
    false,
    true,
  ], [
    Int32(0),
    3,
  ])
  func `natural settlement kills surviving group members`(holdingPipes: Bool, status: Int32)
    async throws
  {
    let redirects = holdingPipes ? "" : ">/dev/null 2>&1"
    let process = try await ProcessSpawner().spawn(ProcessSpec(
      executable: "/bin/sh",
      arguments: [
        "-c",
        "(trap '' TERM; exec /bin/sleep 60) \(redirects) & echo $!; exit \(status)",
      ],
      environment: [:],
    ))
    defer { _ = kill(-process.pid, SIGKILL) }
    var bytes = Data()
    var ending: ProcessEvent?
    let started = ContinuousClock.now
    for await event in process.events {
      if case let .output(.stdout, data) = event {
        bytes.append(data)
      } else {
        ending = event
      }
    }
    let child = try #require(Int32(String(decoding: bytes, as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)))
    // The descendant holds a 60 second sleep. Any bound well under that proves
    // settlement did not wait for it; a tight one only proves the box was idle.
    #expect(ContinuousClock.now - started < .seconds(10))
    #expect(ending == .exited(status))
    #expect(
      await eventually { kill(child, 0) != 0 },
      "natural settlement must not leave its descendant running",
    )
  }
  // @use-case:end workers.process.an-exit-ends-the-process-group#unit-tests.natural-settlement-kills-surviving-group-members
}
