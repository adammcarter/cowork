import CoworkRecords
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport

@Suite("workers.process.stopping-ends-the-process-group")
struct StoppingEndsTheProcessGroupTests {
  // @use-case:workers.process.stopping-ends-the-process-group#unit-tests.stop-kills-descendants-even-after-their-leader-exits
  @Test(arguments: [
    false,
    true,
  ])
  func `stop kills descendants even after their leader exits`(leaderExits: Bool) async throws {
    let process = try await spawn(leaderExits: leaderExits)
    let output = Observed<Data>()
    let consuming = Task {
      var bytes = Data()
      for await event in process.events {
        if case let .output(.stdout, data) = event {
          bytes.append(data)
          await output.put(bytes)
        }
      }
    }
    #expect(await eventually {
      await output.value.map(Self.hasReadyProcess) == true
    })
    let bytes = try #require(await output.value)
    let child = try #require(String(decoding: bytes, as: UTF8.self).split(separator: "\n")
      .compactMap { Int32($0) }.first)
    defer { _ = kill(child, SIGKILL)
      _ = kill(-process.pid, SIGKILL)
    }
    #expect(getpgid(child) == process.pid, "Foundation launches an isolated process group")
    if leaderExits {
      let input = try #require(process as? any ProcessInputWriting)
      await input.closeInput()
      #expect(await eventually { kill(process.pid, 0) != 0 })
    }
    let stopped = Observed<Bool>()
    let gracePeriod = Duration.milliseconds(50)
    let stopping = Task {
      await process.stop(gracePeriod: gracePeriod)
      await stopped.put(true)
    }
    #expect(
      await eventually(within: gracePeriod * 200) { await stopped.value == true },
      "stop must have a bounded drain",
    )
    #expect(
      await eventually { kill(child, 0) != 0 },
      "stop must terminate the surviving descendant",
    )
    _ = kill(child, SIGKILL)
    _ = kill(-process.pid, SIGKILL)
    await stopping.value
    await consuming.value
  }
  // @use-case:end workers.process.stopping-ends-the-process-group#unit-tests.stop-kills-descendants-even-after-their-leader-exits
}

private extension StoppingEndsTheProcessGroupTests {
  func spawn(leaderExits: Bool) async throws -> any ProcessHandle {
    let suffix = leaderExits ? "exit 0" : "wait"
    // The descendant ignores TERM, so group KILL must still happen after the leader is gone.
    let script =
      "(trap '' TERM; echo ready; exec /bin/sleep 60) & child=$!; echo $child; read release; " +
      suffix
    let spawner: any ProcessSpawning = ProcessSpawner()
    return try await spawner.spawn(ProcessSpec(
      executable: "/bin/sh",
      arguments: [
        "-c",
        script,
      ],
      environment: [:],
      keepInputOpen: true,
    ))
  }

  static func hasReadyProcess(_ bytes: Data) -> Bool {
    let lines = String(decoding: bytes, as: UTF8.self)
      .split(separator: "\n", omittingEmptySubsequences: false).dropLast()
    return lines.contains("ready") && lines.contains { Int32($0) != nil }
  }
}
