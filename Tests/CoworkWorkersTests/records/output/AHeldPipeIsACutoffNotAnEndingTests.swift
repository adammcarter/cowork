import CoworkRecords
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("records.output.a-held-pipe-is-a-cutoff-not-an-ending")
struct AHeldPipeIsACutoffNotAnEndingTests {
  // @use-case:records.output.a-held-pipe-is-a-cutoff-not-an-ending#unit-tests.a-helper-holding-stdout-makes-that-channel-a-forced-cutoff
  @Test func `a helper holding stdout makes that channel a forced cutoff`() async throws {
    let spawner: any ProcessSpawning = ProcessSpawner()
    let process = try await spawner.spawn(ProcessSpec(
      executable: "/bin/sh",
      arguments: [
        "-c",
        "echo before; /bin/sleep 60 & exit 0",
      ],
      environment: [:],
    ))
    defer { _ = kill(-process.pid, SIGKILL) }
    var bytes = Data()
    for await event in process.events {
      if case let .output(.stdout, chunk) = event {
        bytes.append(chunk)
      }
    }
    let endings = await process.streamEndings()
    #expect(endings[.stdout] == .forcedCutoff, "cowork stopped listening; nobody saw an eof")
    #expect(endings[.stdout]?.isCompleteSuffix == false)
    #expect(bytes == Data("before\n".utf8), "what it said before exiting is still kept")
  }

  // @use-case:end records.output.a-held-pipe-is-a-cutoff-not-an-ending#unit-tests.a-helper-holding-stdout-makes-that-channel-a-forced-cutoff

  // @use-case:records.output.a-held-pipe-is-a-cutoff-not-an-ending#unit-tests.a-channel-that-reached-end-of-file-in-the-same-run-still-reads-eof
  @Test func `a channel that reached end of file in the same run still reads eof`() async throws {
    let spawner: any ProcessSpawning = ProcessSpawner()
    let process = try await spawner.spawn(ProcessSpec(
      executable: "/bin/sh",
      arguments: [
        "-c",
        // stdout is closed before the helper exists, so its end-of-file is
        // the leader's own; the helper inherits stderr and holds it open.
        "echo out; exec 1>&-; /bin/sleep 60 & exit 0",
      ],
      environment: [:],
    ))
    defer { _ = kill(-process.pid, SIGKILL) }
    for await _ in process.events {}
    let endings = await process.streamEndings()
    #expect(endings[.stdout] == .eof)
    #expect(endings[.stderr] == .forcedCutoff)
  }

  // @use-case:end records.output.a-held-pipe-is-a-cutoff-not-an-ending#unit-tests.a-channel-that-reached-end-of-file-in-the-same-run-still-reads-eof

  // @use-case:records.output.a-held-pipe-is-a-cutoff-not-an-ending#unit-tests.a-channel-still-open-has-no-ending-to-state
  @Test func `a channel still open has no ending to state`() async throws {
    let pipe = Pipe()
    let reader = try ProcessPipeReader(pipe.fileHandleForReading)
    let output = MockHeldProcessOutput()
    try pipe.fileHandleForWriting.write(contentsOf: Data("hello".utf8))
    await reader.start(into: output, as: .stdout, completed: {})
    await output.waitUntilSending()
    #expect(await reader.howItEnded() == nil)
    _ = await reader.finishReading()
    await output.resume()
    await reader.joined()
    #expect(await reader.howItEnded() == .forcedCutoff)
    try pipe.fileHandleForWriting.close()
  }

  // @use-case:end records.output.a-held-pipe-is-a-cutoff-not-an-ending#unit-tests.a-channel-still-open-has-no-ending-to-state

  // @use-case:records.output.a-held-pipe-is-a-cutoff-not-an-ending#unit-tests.a-closed-writer-is-a-clean-end-of-file
  @Test func `a closed writer is a clean end of file`() async throws {
    let pipe = Pipe()
    let reader = try ProcessPipeReader(pipe.fileHandleForReading)
    let output = MockHeldProcessOutput()
    try pipe.fileHandleForWriting.close()
    await reader.start(into: output, as: .stdout, completed: {})
    await reader.joined()
    #expect(await reader.howItEnded() == .eof)
  }
  // @use-case:end records.output.a-held-pipe-is-a-cutoff-not-an-ending#unit-tests.a-closed-writer-is-a-clean-end-of-file
}
