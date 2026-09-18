//: @use-case:workers.capture.a_real_backend_streams_its_transcript_live
import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The one suite that drives a REAL agent CLI.
///
/// Everything else here hands a fake or /bin/sh to the launcher, and both write
/// promptly and exit. A real backend does neither: it speaks its own wire
/// format, thinks for a while before saying anything, and decides for itself
/// when to flush. A dispatch once wrote nothing to disk until the moment it
/// ended, on every backend at once, and the whole suite stayed green — because
/// nothing in it had ever watched a real one.
///
/// Off by default: these spend real tokens against the machine's own
/// credentials. `COWORK_LIVE=1 swift test --filter ARealBackend`.
@Suite("workers.capture.a_real_backend_streams_its_transcript_live")
struct ARealBackendStreamsItsTranscriptLiveTests {
  static let backends = ["claude", "codex", "cursor", "grok", "opencode"]

  /// A machine that can dispatch none of them would pass every case below
  /// without proving anything, so that is itself a failure: this suite is only
  /// worth having where it can actually reach a backend.
  @Test(.live) func `this machine can dispatch at least one real backend`() throws {
    let reachable = try Self.backends.filter { try LiveBackendStage(backend: $0) != nil }
    #expect(
      !reachable.isEmpty,
      "none of \(Self.backends) is usable here, so nothing below proves anything",
    )
  }

  @Test(.live, arguments: backends)
  func `a real backend's bytes reach the store before it ends`(backend: String) async throws {
    // A backend this machine has not installed or not authenticated cannot be
    // dispatched at all; the case above is what stops that hiding the lot.
    guard let stage = try LiveBackendStage(backend: backend) else { return }

    let run = try await stage.dispatch(
      task: "Reply with the single word READY and stop. Do not use any tools.",
    )

    #expect(
      run.bytesWhileRunning > 0,
      "\(backend): nothing on disk for the whole run — \(run.samples)",
    )
    #expect(
      run.sealedBytes >= run.bytesWhileRunning,
      "\(backend): the transcript shrank after the run ended",
    )
  }

  @Test(.live, arguments: backends)
  func `a real backend leaves its answer behind`(backend: String) async throws {
    guard let stage = try LiveBackendStage(backend: backend) else { return }

    let run = try await stage.dispatch(
      task: "Reply with the single word READY and stop. Do not use any tools.",
    )

    // A raw row has no extractor, so its transcript IS its answer and the
    // record keeps none; every other row must have picked one out.
    if stage.extracts {
      let answer = try #require(run.answer, "\(backend): no answer on the record")
      #expect(!answer.isEmpty)
    }
    #expect(run.sealedBytes > 0, "\(backend): no transcript at all")
  }

  /// Refused at launch rather than spawned and waited on: there is no process
  /// to produce output, so a caller is told immediately instead of watching an
  /// empty transcript for a worker that was never going to write to it.
  @Test(.live) func `a backend that cannot run is refused, and does not hang`() async throws {
    let stage = try #require(try LiveBackendStage(
      backend: "missing",
      executable: "/nonexistent/agent-that-is-not-installed",
    ))

    await #expect(throws: (any Error).self) {
      _ = try await stage.dispatch(task: "anything")
    }
  }
}

//: @use-case:end workers.capture.a_real_backend_streams_its_transcript_live
