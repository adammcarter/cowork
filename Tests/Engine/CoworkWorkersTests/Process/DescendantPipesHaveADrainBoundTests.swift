//: @use-case:workers.process.descendant_pipes_have_a_drain_bound
import CoworkRecords
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport

@Suite("workers.process.descendant_pipes_have_a_drain_bound")
struct DescendantPipesHaveADrainBoundTests {
  @Test(arguments: ["/bin/sleep 60 & exit 0", "echo before; /bin/sleep 60 & exit 0"])
  func `leader exit finishes despite inherited descendant pipes`(script: String) async throws {
    let spawner: any ProcessSpawning = ProcessSpawner()
    let process = try await spawner.spawn(ProcessSpec(
      executable: "/bin/sh",
      arguments: ["-c", script],
      environment: [:],
    ))
    defer { _ = kill(-process.pid, SIGKILL) }
    let observed = Observed<[ProcessEvent]>()
    let consuming = Task {
      var events: [ProcessEvent] = []
      for await event in process.events {
        events.append(event)
      }
      await observed.put(events)
    }
    #expect(
      await eventually(within: .seconds(1)) { await observed.value != nil },
      "exit must settle within the 250 ms drain allowance plus scheduler headroom",
    )
    _ = kill(-process.pid, SIGKILL)
    await consuming.value
    let events = try #require(await observed.value)
    #expect(events.last == .exited(0))
    if script.hasPrefix("echo") {
      let bytes = events.reduce(into: Data()) { result, event in
        if case let .output(.stdout, chunk) = event {
          result.append(chunk)
        }
      }
      #expect(bytes == Data("before\n".utf8))
    }
  }
}

//: @use-case:end workers.process.descendant_pipes_have_a_drain_bound
