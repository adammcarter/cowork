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
/// credentials, on the one backend the run names.
/// `COWORK_LIVE=1 COWORK_LIVE_BACKEND=codex/gpt-5.6-luna COWORK_LIVE_EFFORT=low swift test --filter ARealBackend`.
@Suite("workers.capture.a-real-backend-streams-its-transcript-live")
struct ARealBackendStreamsItsTranscriptLiveTests {
  // @use-case:workers.capture.a-real-backend-streams-its-transcript-live#unit-tests.this-machine-can-dispatch-at-least-one-real-backend
  /// A named backend this machine cannot dispatch would pass every case below
  /// without proving anything, so that is itself a failure: this suite is only
  /// worth having where it can actually reach the backend it was given. Naming
  /// none is refused with what to set.
  @Test(.live) func `this machine can dispatch at least one real backend`() throws {
    let stage = try LiveBackendStage.named()
    #expect(
      stage != nil,
      "\(LiveBackendStage.backendVariable) names a backend this machine cannot dispatch",
    )
  }

  // @use-case:end workers.capture.a-real-backend-streams-its-transcript-live#unit-tests.this-machine-can-dispatch-at-least-one-real-backend

  // @use-case:workers.capture.a-real-backend-streams-its-transcript-live#unit-tests.a-real-backend-streams-while-it-works-and-leaves-its-answer-behind
  /// One dispatch, on the named backend, both facts read from it: these cost
  /// money, so asking the same question twice would double the bill for no
  /// more proof.
  @Test(.live)
  func `a real backend streams while it works and leaves its answer behind`() async throws {
    // A backend this machine has not installed or not authenticated cannot be
    // dispatched at all; the case above is what stops that hiding it.
    guard let stage = try LiveBackendStage.named() else { return }
    let backend = stage.backend

    let run = try await stage.dispatch(
      task: "Reply with the single word READY and stop. Do not use any tools.",
    )

    // The claim is not "bytes exist" — they would after any run, including one
    // that wrote everything at the very end. It is that bytes existed at a
    // moment this dispatch had not finished.
    #expect(
      run.sawBytesBeforeEnding,
      "\(backend): no bytes on disk before the ending; state \(run.state)",
    )
    #expect(run.bytesWhenFirstSeen > 0)

    // A raw row has no extractor, so its transcript IS its answer and the
    // record keeps none; every other row must have picked one out.
    if stage.extracts {
      let answer = try #require(run.answer, "\(backend): no answer on the record")
      #expect(!answer.isEmpty)
    }
    #expect(run.sealedBytes >= run.bytesWhenFirstSeen, "\(backend): the transcript shrank")
  }

  // @use-case:end workers.capture.a-real-backend-streams-its-transcript-live#unit-tests.a-real-backend-streams-while-it-works-and-leaves-its-answer-behind

  // @use-case:workers.capture.a-real-backend-streams-its-transcript-live#unit-tests.a-backend-that-cannot-run-is-refused-and-does-not-hang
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
  // @use-case:end workers.capture.a-real-backend-streams-its-transcript-live#unit-tests.a-backend-that-cannot-run-is-refused-and-does-not-hang
}
