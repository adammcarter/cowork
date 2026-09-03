//: @use-case:dispatch.start.an_unsupported_dispatch_is_refused_before_any_side_effect
import Foundation
import Testing

/// The journey for `dispatch.start.an_unsupported_dispatch_is_refused_before_any_side_effect`.
///
/// A refusal has two jobs: say what was wrong in words the caller can act on,
/// and leave the machine exactly as it found it. The second is what makes this
/// worth a real server — "nothing was left behind" is a claim about a store, a
/// filesystem and a process table, and none of the three exists below the
/// transport.
///
/// The task payloads are shaped like commands on purpose and every one of them
/// names `/tmp/cowork-must-not-exist`, asserted absent before and after. A
/// refusal that had begun acting on the request before deciding against it
/// would leave that file behind rather than merely being hard to detect.
///
/// FOUR of the row's named triggers are not exercised, because this build does
/// not have them: `interactive`, standing instructions and worktree
/// provisioning are placeholders in the unit tests and are absent from the
/// served schema, and a profile-masked backend cannot be reached at all — the
/// server never reads a project's own file, so its profile selection is always
/// absent and nothing is ever masked. The refusal exists in the dispatcher and
/// its unit test passes; no caller can provoke it.
@Suite
struct RefusedBeforeAnySideEffectJourney {
    private let stage: JourneyStage
    private let canary = "/tmp/cowork-must-not-exist"

    init() throws {
        stage = try JourneyStage()
    }

    private func configured() throws -> [String: String] {
        try stage.configured(
            stage.backend("alpha", running: try stage.script("alpha", "echo ran"))
                + stage.backend("beta", running: try stage.script("beta", "echo ran")))
    }

    /// Every dispatch record the store holds. Identifiers are minted with a
    /// `d_` prefix, so cowork's own bookkeeping directories cannot be mistaken
    /// for one.
    private func recordedDispatches() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: stage.path("dispatches")))?
            .filter { $0.hasPrefix("d_") } ?? []
    }

    @Test func `every refusal names its cause and leaves nothing behind`() throws {
        #expect(!FileManager.default.fileExists(atPath: canary))
        let hostile = "touch \(canary)"

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "", "backend": "alpha", "workspace": NSNull()]) },
            { _ in .call(id: 3, "dispatch_start",
                         ["intent": "a journey dispatch", "task": hostile, "backend": "alphaa", "workspace": NSNull()]) },
            { _ in .call(id: 4, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "\(hostile)\u{0}injected", "backend": "alpha",
                          "workspace": NSNull()]) },
            { _ in .call(id: 5, "dispatch_start",
                         ["intent": "a journey dispatch", "task": hostile, "backend": "alpha\u{0}beta",
                          "workspace": NSNull()]) },
            { _ in .call(id: 6, "dispatch_start",
                         ["intent": "a journey dispatch", "task": hostile, "backend": "alpha"]) },
        ], environment: try configured())

        for id in 2...6 {
            let answer = try #require(replies[id])
            #expect(answer.isError, "refusal \(id) was answered as a success")
            #expect(answer.text.hasPrefix("refused: "),
                    "the caller's to correct, not a fault in cowork")
        }

        #expect(try #require(replies[2]).text.contains("empty task"))
        let unknown = try #require(replies[3]).text
        #expect(unknown.contains("no such backend: alphaa"))
        #expect(unknown.contains("Configured backends: alpha, beta"),
                "a real alternative is offered where one exists")
        for id in 4...5 {
            #expect(try #require(replies[id]).text.contains("NUL byte"),
                    "a NUL ends a C string, so a truncated path is a different programme")
        }
        #expect(try #require(replies[6]).text == """
            refused: dispatch_start needs workspace as null, "provisioned", or an absolute path \
            beginning with "/"; relative and "~" paths are not expanded
            """)

        #expect(recordedDispatches().isEmpty, "no identifier was minted and nothing was written")
        #expect(!FileManager.default.fileExists(atPath: canary),
                "and no payload was ever interpreted on the way to refusing it")
    }

    @Test func `a refused dispatch is not an identifier a caller can go on to use`() throws {
        // The refusal has to be the END of the dispatch, not a message beside
        // one. A store that had written a record anyway would answer `status`
        // for work that was never accepted.
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "work", "backend": "gamma", "workspace": NSNull()]) },
            { _ in .call(id: 3, "dispatch_status", ["id": "d_never-minted"]) },
        ], environment: try configured())

        #expect(try #require(replies[2]).isError)
        let read = try #require(replies[3])
        #expect(read.isError)
        #expect(read.text.contains("no such dispatch"))
        #expect(recordedDispatches().isEmpty)
    }
}
//: @use-case:end dispatch.start.an_unsupported_dispatch_is_refused_before_any_side_effect
