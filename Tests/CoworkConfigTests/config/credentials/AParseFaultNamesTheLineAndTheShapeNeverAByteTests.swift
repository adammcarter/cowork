import Testing
import TestSupport
@testable import CoworkConfig

/// A parse refusal carries the path, the line number and the kind of fault,
/// and never any byte of the file.
@Suite("config.credentials.a-parse-fault-names-the-line-and-the-shape-never-a-byte")
struct AParseFaultNamesTheLineAndTheShapeNeverAByteTests {
  // @use-case:config.credentials.a-parse-fault-names-the-line-and-the-shape-never-a-byte#unit-tests.the-refusal-names-the-path-and-line-3-and-the-fault-and-no-value
  @Test func `the refusal names the path and line 3 and the fault, and no value`() throws {
    let stage = try CredentialFileStage()
    let file = try stage
      .env("SECRET_ABOVE=sk-above-secret\nOK=1\nthis is broken\nSECRET_BELOW=sk-below\n")
    var fault: CredentialSourceFault?
    do {
      _ = try file.load()
    } catch {
      fault = error
    }
    guard case let .malformed(path, line, kind)? = fault else {
      Issue.record("expected malformed, got \(String(describing: fault))")
      return
    }
    #expect(path == stage.envPath)
    #expect(line == 3)
    #expect(kind.contains("equals"))
    let words = "\(path) \(line) \(kind)"
    #expect(!words.contains("sk-above-secret"))
    #expect(!words.contains("sk-below"))
    #expect(!words.contains("this is broken"), "not even the offending line's bytes")
  }

  // @use-case:end config.credentials.a-parse-fault-names-the-line-and-the-shape-never-a-byte#unit-tests.the-refusal-names-the-path-and-line-3-and-the-fault-and-no-value

  // @use-case:config.credentials.a-parse-fault-names-the-line-and-the-shape-never-a-byte#unit-tests.a-bad-name-at-line-1-is-reported-as-line-1-with-its-own-kind
  @Test func `a bad name at line 1 is reported as line 1 with its own kind`() throws {
    let stage = try CredentialFileStage()
    let file = try stage.env("lower=x\n")
    var fault: CredentialSourceFault?
    do {
      _ = try file.load()
    } catch {
      fault = error
    }
    guard case let .malformed(_, line, kind)? = fault else {
      Issue.record("expected malformed")
      return
    }
    #expect(line == 1)
    #expect(kind.contains("UPPER_SNAKE_CASE"))
    #expect(!kind.contains("lower"))
  }
  // @use-case:end config.credentials.a-parse-fault-names-the-line-and-the-shape-never-a-byte#unit-tests.a-bad-name-at-line-1-is-reported-as-line-1-with-its-own-kind
}
