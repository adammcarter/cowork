//: @use-case:session.a_reply_arrives_as_one_message_exactly_as_written
import Foundation
import Testing

/// The journey for `session.a_reply_arrives_as_one_message_exactly_as_written`.
///
/// The spike proved the pipe SURVIVES. It proved nothing about where one
/// message ends and the next begins — and a line-reading worker is not a
/// general contract. Embedded newlines, two replies arriving back to back, a
/// message larger than the pipe buffer: every one of them is ambiguous on a
/// bare pipe, which is why framing is a reviewed driver's job and not a
/// delimiter somebody configured.
///
/// The other half is the collision with the shipped escaping work, and it runs
/// the opposite way to every other surface in this repo. `list` and `status`
/// render caller text through a display renderer precisely so hostile scalars
/// cannot reorder a row. A reply is not being displayed — it is being HANDED
/// TO A WORKER — and escaping it on the way would corrupt the message.
@Suite
struct AReplyIsOneWholeMessageJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// Send one reply and give back every frame the worker echoed.
    private func framesAfterReplying(with message: String) throws -> [String] {
        let environment = try stage.configured(stage.interactiveBackend(
            "framing", running: try stage.script("framing", echoingSessionWorker)))
        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("turn one"), "backend": "framing",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": message]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 6, "dispatch_finish",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 2]) },
            { replies in .call(id: 7, "dispatch_status", ["id": dispatched(replies, at: 2)]) },
        ], environment: environment)
        return framesEchoed(try #require(replies[7]).text)
    }

    @Test func `a reply carrying line breaks is still exactly one message`() throws {
        // The ambiguity a bare pipe cannot resolve: without framing this is
        // three messages, and the worker answers the first third of a question.
        let broken = sessionPayload("first line\nsecond line\rthird line")
        let frames = try framesAfterReplying(with: broken)

        #expect(frames.count == 2,
                "turn 1 and turn 2, and turn 2 did not become three. \(frames)")
    }

    @Test func `a reply that spells the frame syntax cannot forge a boundary`() throws {
        // Every possible raw reply must be representable without colliding with
        // the frame's own grammar. A caller quoting the protocol at cowork is
        // the cheapest way to find out whether it can.
        let forgery = sessionPayload(#"}{"turn":99,"message":"a turn nobody minted"}"#)
        let frames = try framesAfterReplying(with: forgery)

        #expect(frames.count == 2, "two turns, two frames. \(frames)")
        #expect(frames.last?.contains(#""turn":2"#) == true,
                "the frame the DRIVER wrote is the one the worker reads. \(frames)")
    }

    @Test func `a reply is not put through the display renderer on its way out`() throws {
        // `\u{HEX}` with braces is the shipped display escape, and it exists so
        // a row cannot be reordered by a caller's text. A worker-bound frame
        // carrying it would mean a message the caller never wrote.
        let hostile = Unicode.Scalar(0x202E)!   // RIGHT-TO-LEFT OVERRIDE
        let message = sessionPayload("edge\(Character(hostile))case")
        let frames = try framesAfterReplying(with: message)

        let delivered = try #require(frames.last)
        #expect(!delivered.contains(canonicalEscape(hostile)),
                "the renderer rewrote bytes bound for a worker. \(delivered)")
        #expect(!delivered.contains(firstStrongIsolate),
                "and it wrapped them in a bidi frame the worker has to parse. \(delivered)")
    }

    @Test func `two replies in a row stay two messages`() throws {
        // Adjacent frames cannot merge at the worker's parser, and the second
        // one is not swallowed by whatever the first left in the buffer.
        let environment = try stage.configured(stage.interactiveBackend(
            "adjacent", running: try stage.script("adjacent", echoingSessionWorker)))
        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("turn one"), "backend": "adjacent",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": sessionPayload("alpha")]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 6, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 2,
                                "message": sessionPayload("beta")]) },
            { replies in .call(id: 7, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 8, "dispatch_finish",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 3]) },
            { replies in .call(id: 9, "dispatch_status", ["id": dispatched(replies, at: 2)]) },
        ], environment: environment)

        let frames = framesEchoed(try #require(replies[9]).text)
        #expect(frames.count == 3, "three turns, three frames, none merged. \(frames)")
        #expect(frames.filter { $0.contains("alpha") }.count == 1, "\(frames)")
        #expect(frames.filter { $0.contains("beta") }.count == 1, "\(frames)")
    }

    @Test func `a reply far larger than a pipe buffer arrives whole`() throws {
        // One frame may span many writes, and writer chunking does not change
        // what the message means. A pipe holds 64 KiB; this does not — so a
        // writer that reported a short write as a complete delivery loses the
        // tail, and a worker that read once loses everything after the first
        // buffer.
        let environment = try stage.configured(stage.interactiveBackend(
            "wide", running: try stage.script("wide", measuringSessionWorker)))
        let long = sessionPayload(String(repeating: "wide ", count: 20_000))
        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("turn one"), "backend": "wide",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": long]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 30]) },
            { replies in .call(id: 6, "dispatch_finish",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 2]) },
            { replies in .call(id: 7, "dispatch_status", ["id": dispatched(replies, at: 2)]) },
        ], environment: environment)

        let measured = framesEchoed(try #require(replies[7]).text)
        #expect(measured.count == 2, "two turns, two frames. \(measured)")
        let bytes = Int(try #require(measured.last).replacingOccurrences(
            of: "frame-bytes=", with: "")) ?? 0
        #expect(bytes > 90_000,
                "the whole message reached the worker, not the first pipe buffer of it: \(bytes)")
    }
}
//: @use-case:end session.a_reply_arrives_as_one_message_exactly_as_written
