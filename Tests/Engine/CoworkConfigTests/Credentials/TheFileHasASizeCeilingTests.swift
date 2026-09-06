//: @use-case:config.credentials.the_file_has_a_size_ceiling
import Foundation
import Testing
import TestSupport
@testable import CoworkConfig

/// The file is read only up to 65,536 bytes inclusive; one byte over is
/// refused by name before any line is judged.
@Suite("config.credentials.the_file_has_a_size_ceiling")
struct TheFileHasASizeCeilingTests {
  @Test func `a file of exactly the ceiling is read`() throws {
    let stage = try CredentialFileStage()
    let filler = String(repeating: "x", count: CredentialFile.ceilingBytes - "KEY=\n".utf8.count)
    let file = try stage.env("KEY=\(filler)\n")
    #expect(try file.value(for: stage.reference("KEY"))?.count == filler.count)
  }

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

  @Test func `a megabyte of garbage is refused in bounded time without being parsed`() throws {
    let stage = try CredentialFileStage()
    let file = try stage.env(Data(repeating: 0xFF, count: 1 << 20))
    let started = ContinuousClock.now
    #expect(throws: CredentialSourceFault.self) { try file.load() }
    #expect(ContinuousClock.now - started < .seconds(1))
  }
}

//: @use-case:end config.credentials.the_file_has_a_size_ceiling
