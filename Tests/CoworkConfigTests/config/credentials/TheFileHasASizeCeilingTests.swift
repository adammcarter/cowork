import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkConfig

/// The file is read only up to 65,536 bytes inclusive; one byte over is
/// refused by name before any line is judged.
@Suite("config.credentials.the-file-has-a-size-ceiling")
struct TheFileHasASizeCeilingTests {
  // @use-case:config.credentials.the-file-has-a-size-ceiling#unit-tests.growth-during-the-read-cannot-return-more-than-the-byte-ceiling
  @Test(.soak) func `growth during the read cannot return more than the byte ceiling`(
  ) async throws {
    let stage = try CredentialFileStage()
    let filler = String(repeating: "x", count: CredentialFile.ceilingBytes - 4)
    let file = try stage.env("KEY=\(filler)")
    let writer = open(stage.envPath, O_WRONLY | O_CLOEXEC)
    try #require(writer >= 0)
    defer { close(writer) }
    let growing = Task.detached {
      while !Task.isCancelled {
        _ = ftruncate(writer, off_t(CredentialFile.ceilingBytes + 1))
        _ = ftruncate(writer, off_t(CredentialFile.ceilingBytes))
      }
    }
    var largest = 0
    var unexpected: CredentialSourceFault?
    for _ in 0 ..< 5000 {
      do {
        let count = try file.value(for: stage.reference("KEY"))?.utf8.count ?? 0
        largest = max(largest, count)
        if largest > filler.utf8.count {
          break
        }
      } catch {
        if case .tooLarge = error {} else {
          unexpected = error
          break
        }
      }
    }
    growing.cancel()
    await growing.value
    #expect(unexpected == nil)
    #expect(largest <= filler.utf8.count)
  }

  // @use-case:end config.credentials.the-file-has-a-size-ceiling#unit-tests.growth-during-the-read-cannot-return-more-than-the-byte-ceiling

  // @use-case:config.credentials.the-file-has-a-size-ceiling#unit-tests.a-file-of-exactly-the-ceiling-is-read
  @Test func `a file of exactly the ceiling is read`() throws {
    let stage = try CredentialFileStage()
    let filler = String(repeating: "x", count: CredentialFile.ceilingBytes - "KEY=\n".utf8.count)
    let file = try stage.env("KEY=\(filler)\n")
    #expect(try file.value(for: stage.reference("KEY"))?.count == filler.count)
  }

  // @use-case:end config.credentials.the-file-has-a-size-ceiling#unit-tests.a-file-of-exactly-the-ceiling-is-read

  // @use-case:config.credentials.the-file-has-a-size-ceiling#unit-tests.one-byte-over-the-ceiling-is-refused-as-too-large-before-any-line-is-judged
  @Test func `one byte over the ceiling is refused as too large, before any line is judged`(
  ) throws {
    let stage = try CredentialFileStage()
    let filler = String(
      repeating: "x",
      count: CredentialFile.ceilingBytes - "KEY=\n".utf8.count + 1,
    )
    let file = try stage.env("KEY=\(filler)\n")
    var fault: CredentialSourceFault?
    do {
      _ = try file.load()
    } catch {
      fault = error
    }
    guard case let .tooLarge(_, bytes, ceiling)? = fault else {
      Issue.record("expected tooLarge, got \(String(describing: fault))")
      return
    }
    #expect(bytes == CredentialFile.ceilingBytes + 1)
    #expect(ceiling == CredentialFile.ceilingBytes)
  }

  // @use-case:end config.credentials.the-file-has-a-size-ceiling#unit-tests.one-byte-over-the-ceiling-is-refused-as-too-large-before-any-line-is-judged

  // @use-case:config.credentials.the-file-has-a-size-ceiling#unit-tests.a-megabyte-of-garbage-is-refused-in-bounded-time-without-being-parsed
  @Test func `a megabyte of garbage is refused in bounded time without being parsed`() throws {
    let stage = try CredentialFileStage()
    let file = try stage.env(Data(repeating: 0xFF, count: 1 << 20))
    let (_, cost) = ThreadWork.cost {
      #expect(throws: CredentialSourceFault.self) { try file.load() }
    }
    // The refusal above is the proof that the megabyte was never parsed; this
    // only catches a change that starts reading it before deciding. The bound
    // wants to be obviously shorter than parsing a megabyte, not a benchmark,
    // and is on the work done rather than on a wall other tests share.
    #expect(cost < .seconds(10), "refused in \(cost) of processor time")
  }
  // @use-case:end config.credentials.the-file-has-a-size-ceiling#unit-tests.a-megabyte-of-garbage-is-refused-in-bounded-time-without-being-parsed
}
