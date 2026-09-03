//: @use-case:session.a_conversation_survives_a_talkative_turn
import Foundation
import Testing

/// A conversation must not be ended by how MUCH a worker said.
///
/// Two slices met here and each was right on its own. One made a handle survive
/// a talkative run by scanning it out of the bytes as they went past, in front
/// of every retention bound. The other ran a conversation as one process per
/// turn, reading each turn's handle out of that turn's own retained transcript —
/// which is a 2000-byte TAIL.
///
/// Together they produced a conversation that ended
/// `session.no-continuation-handle` on turn 1 while the record beside it
/// reported `continuation-handle: present` and `continuation-witness: proven`.
/// Measured against a real codex worker, not reasoned about:
/// `output-dropped-bytes: 6839`, turn 2 unreachable.
///
/// A real agent CLI announces its handle first and then talks for the rest of
/// the run, so this is the ordinary shape rather than an edge case, and nothing
/// in either slice's own suite could see it: each was reading the surface it
/// owned.
@Suite
struct AConversationSurvivesATalkativeTurnJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private static let nonce = "NONCE-4d2b81ff-WRITTEN-BEFORE-THE-FLOOD"
    private static let handle = "handle-said-once-then-buried"

    private func twoTurns() throws -> [Int: [String: Any]] {
        let worker = try stage.script("talkative", ResumePerTurnWorkers
            .rememberingWhileTalkingOverItsHandle(nonceDirectory: stage.path("nonces"),
                                                  nonce: Self.nonce, handle: Self.handle))
        let environment = try stage.configured(
            stage.resumePerTurnBackend("talkative", running: worker))

        return try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": turnPayload("turn one"),
                          "backend": "talkative", "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": turnPayload("turn two")]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 6, "dispatch_finish",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 2]) },
            { replies in .call(id: 7, "dispatch_status", ["id": dispatched(replies, at: 2)]) },
        ], environment: environment)
    }

    @Test func `a turn that talks over its own handle still opens the conversation`() throws {
        let replies = try twoTurns()
        let opened = try #require(replies[3]).text

        #expect(fact("state", in: opened) == "awaiting_input",
                """
                the handle was announced and then buried under the worker's own \
                output. How much a worker says decides nothing about whether it \
                can be continued. \(opened)
                """)
        #expect(!opened.contains(noContinuationHandleEnding),
                "the handle was issued; only the tail lost it. \(opened)")
    }

    /// The same nonce proof, through a flood.
    @Test func `a later turn still remembers what the buried first turn wrote`() throws {
        let replies = try twoTurns()
        let said = spokenOnStdout(try #require(replies[7]).text)

        #expect(said.contains("REMEMBERED \(Self.nonce)"),
                "turn two was launched with the handle turn one buried. \(said)")
        #expect(!said.contains("NO-CONTINUITY"), "\(said)")
    }

    /// The record and the conversation must not disagree about the same fact.
    ///
    /// This is the shape the defect wore: the record's own scanned handle said
    /// `present` and `proven` while the turn reading the tail beside it found
    /// nothing, so one dispatch reported both answers at once and a reader had
    /// no way to tell which was true.
    @Test func `the record's handle and the turn's are the same answer`() throws {
        let replies = try twoTurns()
        let opened = try #require(replies[3]).text
        let closed = try #require(replies[7]).text

        #expect(fact("awaiting-reply-to-turn", in: opened) == "1",
                "the buried handle opened turn 1 rather than ending it. \(opened)")
        #expect(fact("continuation-handle", in: closed) == "present",
                "scanned as the bytes went past, in front of the bound. \(closed)")
        #expect(fact("state", in: closed) == "succeeded",
                "and the conversation closed on its own terms. \(closed)")
    }
}
//: @use-case:end session.a_conversation_survives_a_talkative_turn
