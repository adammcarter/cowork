import Foundation
import Testing

/// WHAT `finish` MEANS INSIDE A CONVERSATION, and it had two answers.
///
/// The tool tells every worker that calls it: *"what you have just said decides
/// how that ending is judged and what it carried."* On a one-shot both halves
/// were true. On a SESSION only the first was: a worker declaring `succeeded`
/// with deliverables on turn 1 of 3 had its verdict read — a failed turn ends
/// the dispatch — and its deliverables dropped on the floor, because
/// `concludedATurn` reads the statement for the outcome and never forwards the
/// list, and the turn's channel is removed the moment the turn settles.
///
/// So the reply was making a promise the code did not keep, on the tool a worker
/// is most likely to trust, in the run where it is hardest to notice: the caller
/// simply never sees what turn 1 made.
///
/// **The answer chosen is that `finish` inside a session means the same thing it
/// means anywhere: this is what I have produced, and it belongs to the
/// dispatch.** The list accumulates across turns and reaches the caller at
/// settlement, in the order it was reported. That is the same rule the
/// conversation's own OUTPUT already keeps — one dispatch is one sealed
/// generation, appended across its turns rather than replaced by whichever
/// process ran last — and the same rule cowork already applies to a worker it
/// CANCELLED, whose report is kept because "throwing away the report with it
/// would lose the only account of what the run left behind".
///
/// The list is not bounded again here, and that is a decision. A turn is minted
/// by the CALLER replying, never by the worker, so this grows only as fast as
/// the orchestrator itself chooses to make it — which is not a lever a worker
/// holds, and is what the per-statement bound of 32 exists to take away.
@Suite
//: @use-case:dispatch.lifecycle.a_conversation_carries_what_every_turn_produced
struct WhatASessionProducedOnAnEarlyTurnSurvivesJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private static let handle = "handle-session-deliverables"

    /// A resume-per-turn worker that, on its FIRST turn only, reports what it
    /// produced through the real child MCP surface, and then goes on to issue
    /// its handle exactly as any other turn does.
    ///
    /// The `finish` call is a genuine one — `cowork worker` over stdio, one
    /// request at a time, waiting for each reply — so this journey fails if the
    /// declaration is not written as much as if it is written and then lost. Its
    /// log goes to a file and never to stdout, because stdout is where this
    /// worker's continuation handle lives.
    private func reportingOnTurnOne() throws -> String {
        let binary = try coworkBinary().path
        let handshake = #"""
        {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":\#
        "2025-06-18","capabilities":{},"clientInfo":{"name":"a-turn","version":"1"}}}
        """#
        let saying = { (words: String) in #"""
        {"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"tell_parent",\#
        "arguments":{"level":"info","message":"\#(words)"}}}
        """# }
        let reporting = #"""
        {"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"finish",\#
        "arguments":{"outcome":"succeeded","summary":"the first turn made these",\#
        "deliverables":[{"name":"db/migration.sql","detail":"written on turn one"},\#
        {"name":"branch migrate-it","detail":"pushed, 2 commits"}]}}}
        """#
        return """
        resumed=""
        previous=""
        for argument in "$@"; do
          case "$previous" in
            --resume) resumed="$argument" ;;
          esac
          previous="$argument"
        done
        # One call, waited for, the way a client waits. `$2` is the id to watch
        # for and `$3` the log this turn's server is writing.
        post() {
          printf '%s\\n' "$1"
          waited=0
          while ! grep -q '"id":'"$2"',' "$3" 2>/dev/null && [ $waited -lt 200 ]; do
            sleep 0.05
            waited=$((waited + 1))
          done
        }
        if [ -n "$resumed" ]; then
          # THE LATER TURN SPEAKS TOO, through its own per-turn channel, into
          # the same per-dispatch journal. That pairing is the whole point.
          {
            printf '%s\\n' '\(handshake)'
            printf '%s\\n' '{"jsonrpc":"2.0","method":"notifications/initialized"}'
            post '\(saying("\(Self.laterTurnSaid)"))' 2 '\(stage.path("turn-two.log"))'
          } | "\(binary)" worker > '\(stage.path("turn-two.log"))' 2>&1
          printf '{"h":"%s","text":"LATER TURN %s"}\\n' "$resumed" "$1"
          exit 0
        fi
        {
          printf '%s\\n' '\(handshake)'
          printf '%s\\n' '{"jsonrpc":"2.0","method":"notifications/initialized"}'
          post '\(saying("\(Self.firstTurnSaid)"))' 2 '\(stage.path("turn-one.log"))'
          post '\(reporting)' 3 '\(stage.path("turn-one.log"))'
        } | "\(binary)" worker > '\(stage.path("turn-one.log"))' 2>&1
        printf '{"h":"\(Self.handle)","text":"TURN ONE REPORTED"}\\n'
        exit 0
        """
    }

    private static let firstTurnSaid = "the first turn is under way"
    private static let laterTurnSaid = "the second turn is under way"

    /// Two turns and a close: report on turn 1, an ordinary turn 2, then the
    /// caller commits the conversation.
    private func twoTurnsAndAClose() throws -> [Int: [String: Any]] {
        let worker = try stage.script("reporting", try reportingOnTurnOne())
        let environment = try stage.configured(
            stage.resumePerTurnBackend("reporting", running: worker))
        return try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": turnPayload("turn one"),
                          "backend": "reporting", "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 30]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": turnPayload("turn two")]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 30]) },
            { replies in .call(id: 6, "dispatch_finish",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 2]) },
            { replies in .call(id: 7, "dispatch_status", ["id": dispatched(replies, at: 2)]) },
        ], environment: environment)
    }

    @Test func `a turn one report is not the dispatch's ending`() throws {
        let replies = try twoTurnsAndAClose()
        let opened = try #require(replies[3]).text

        // The half that already worked, kept honest: a declared `succeeded` on
        // turn 1 is a TURN boundary, not the conversation's ending.
        #expect(fact("state", in: opened) == "awaiting_input", "\(opened)")
        #expect(fact("awaiting-reply-to-turn", in: opened) == "1", "\(opened)")
    }

    @Test func `what turn one produced reaches the caller at the end`() throws {
        let replies = try twoTurnsAndAClose()
        let closed = try #require(replies[7]).text

        #expect(closed.contains("deliverable: db/migration.sql"), """
        THE PROMISE THE REPLY MAKES. `finish` told this worker that what it said decides \
        "what it carried", and on a session it carried nothing: the statement was read for \
        its verdict and its list discarded, then the turn's channel was removed. \(closed)
        """)
        #expect(closed.contains("deliverable-detail: written on turn one"), "\(closed)")
        #expect(closed.contains("deliverable: branch migrate-it"), "\(closed)")
        #expect(closed.contains("deliverable-detail: pushed, 2 commits"), "\(closed)")
    }

    /// **The journal is the CONVERSATION'S, so its seal has to be too.**
    ///
    /// A turn gets a fresh declaration channel, because a statement turn 1 wrote
    /// must not be read again as turn 2's. The journal is deliberately not
    /// fresh — a parent reading a five-turn session must not be shown only the
    /// fifth turn's chatter — and once each entry carries the token it was
    /// written under, the SEAL is part of that sameness. A per-turn token, with
    /// the record naming turn 1's, would have every later turn's words filtered
    /// out as somebody else's and its questions invisible to the watcher: the
    /// deadlock the seal exists beside, coming back through the session door.
    @Test func `every turn's words are this dispatch's, not only the first turn's`() throws {
        let replies = try twoTurnsAndAClose()
        let closed = try #require(replies[7]).text

        #expect(closed.contains(Self.firstTurnSaid), "\(closed)")
        #expect(closed.contains(Self.laterTurnSaid), """
        Turn two spoke through turn two's channel into the dispatch's own journal. A seal \
        minted per TURN, checked against the one token the record carries, loses it. \(closed)
        """)
        #expect(closed.contains("worker-said: 2"), "\(closed)")
    }

    @Test func `the conversation still ran its later turn`() throws {
        let replies = try twoTurnsAndAClose()
        let closed = try #require(replies[7]).text
        let said = spokenOnStdout(closed)

        // The control. A build that kept turn 1's list by never advancing past
        // turn 1 would pass the assertion above and nothing else.
        #expect(said.contains("LATER TURN"), "turn two ran and was resumed. \(said)")
        #expect(said.contains(turnPayload("turn two")), "\(said)")
    }
}
//: @use-case:end dispatch.lifecycle.a_conversation_carries_what_every_turn_produced
