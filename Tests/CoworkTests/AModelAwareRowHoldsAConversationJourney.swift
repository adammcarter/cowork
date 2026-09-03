//: @use-case:session.a_model_aware_row_holds_a_conversation
import Foundation
import Testing

/// A row that takes a model at dispatch can hold a conversation, and every turn
/// runs the model and the effort the caller named.
///
/// **Measured 2026-09-03, and it cost the owner the whole feature.** The guard
/// refusing `model_args` beside a session driver was written for
/// `cowork-session-v1`, which launches through its own pipe and never runs the
/// row's argv — under it a model named at dispatch has nowhere to go. The rule
/// was then applied unchanged to `resume-per-turn`, whose every turn IS the
/// row's launch. Once every row took a model, no row could hold a conversation,
/// and `dispatch_reply` answered `notASession` on every dispatch on the
/// machine. Correcting a brief meant cancelling and starting over; a
/// thirty-five minute run was thrown away to fix one wrong assumption.
///
/// The second half is the one nothing downstream can see. A later turn launched
/// without the model, or without the effort, runs a different model or thinks
/// less hard than the turn it continues — and answers just as fluently. So each
/// turn here writes down the argv it was launched with, and the journey reads
/// it back for every turn, not only the first.
@Suite
struct AModelAwareRowHoldsAConversationJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private static let nonce = "NONCE-7b3e19c2-A-MODEL-ROW-WROTE-THIS"
    private static let handle = "handle-model-aware-conversation"
    private static let model = "harness-model-9"
    private static let effort = "xhigh"

    private func conversation() throws -> [Int: [String: Any]] {
        let worker = try stage.script("argv-reporter", ResumePerTurnWorkers
            .rememberingAndReportingItsArgv(nonceDirectory: stage.path("nonces"),
                                            nonce: Self.nonce, handle: Self.handle))
        let environment = try stage.configured(
            stage.resumePerTurnBackend("modelled", running: worker, also: """
            model_args = ["-m", "{model}"]
            effort_args = ["--effort", "{effort}"]
            """))

        return try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": turnPayload("turn one"),
                          "backend": "modelled/\(Self.model)", "effort": Self.effort,
                          "workspace": NSNull(), "interactive": true]) },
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

    /// Every `argv` a turn wrote down, in turn order.
    private func argvPerTurn(_ closed: String) -> [String] {
        spokenOnStdout(closed).components(separatedBy: "\n")
            .compactMap { line -> String? in
                guard let range = line.range(of: "\"argv\":\"") else { return nil }
                let rest = line[range.upperBound...]
                return rest.split(separator: "\"", maxSplits: 1).first.map(String.init)
            }
    }

    @Test func `a model aware row is admitted to a conversation`() throws {
        let replies = try conversation()
        let started = try #require(replies[2])
        let opened = try #require(replies[3]).text

        #expect(!started.isError, """
            a row declaring `model_args` was refused a conversation. That rule belonged to a \
            driver that never ran the row's argv; this one runs it every turn. \(started.text)
            """)
        #expect(fact("state", in: opened) == "awaiting_input", "\(opened)")
        #expect(fact("awaiting-reply-to-turn", in: opened) == "1", "\(opened)")
    }

    @Test func `the conversation really continues`() throws {
        let closed = try #require(try conversation()[7]).text
        let said = spokenOnStdout(closed)

        #expect(said.contains("REMEMBERED \(Self.nonce)"), "\(said)")
        #expect(!said.contains("NO-CONTINUITY"), "\(said)")
        #expect(fact("state", in: closed) == "succeeded", "\(closed)")
    }

    /// **The half nothing downstream can see.** Both turns, not only the first.
    @Test func `every turn is launched with the model and the effort the caller named`() throws {
        let closed = try #require(try conversation()[7]).text
        let turns = argvPerTurn(closed)

        #expect(turns.count == 2, "two turns ran, two argv lines expected: \(turns)")
        for (index, argv) in turns.enumerated() {
            #expect(argv.contains("<-m><\(Self.model)>"), """
                turn \(index + 1) was launched without the model the caller named, so it ran \
                whatever the harness defaults to and answered as if it were the same worker: \
                \(argv)
                """)
            #expect(argv.contains("<--effort><\(Self.effort)>"), """
                turn \(index + 1) was launched without the effort the caller named, so it thought \
                less hard than the turn it continues and nothing downstream can tell: \(argv)
                """)
        }
    }

    @Test func `status names the model and the effort of the whole conversation`() throws {
        let closed = try #require(try conversation()[7]).text

        #expect(fact("model", in: closed) == Self.model, "\(closed)")
        #expect(fact("effort", in: closed) == Self.effort, "\(closed)")
    }
}
//: @use-case:end session.a_model_aware_row_holds_a_conversation
