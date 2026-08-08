@testable import CoworkKit
import Foundation
import Testing

/// The rule, for every state the vocabulary holds — including the two no
/// journey can catch.
///
/// The next-call design makes the directive a pure function of the state cowork
/// already renders: four live states get a line, six endings get silence. Eight
/// of the ten can be reached over the wire against a real worker, and the
/// journeys reach them. `queued` and `launching` cannot — they are the windows
/// between a record being written and a worker being registered, and a journey
/// that tried to catch one would be timing the machine rather than testing
/// cowork. So they are pinned here, where a state is a value rather than a race.
///
/// **The table below IS the spec, written out rather than derived.** Asking
/// `isTerminal` what to expect would let a build with a wrong `isTerminal`
/// define its own expectations and pass, and `isTerminal` is exactly the
/// discriminator the design bets on. What IS derived is the table's
/// COMPLETENESS: it is checked against `DispatchState.allCases`, so a tenth
/// state becoming an eleventh cannot slip through by not being listed.
///
/// **The seam, named out loud, because RED does not usually get to pick one.**
/// This suite asserts on `DispatchStatus.rendered`. `Status.swift` says why
/// that is the right place in its own words — "which facts appear, in what
/// order, and how absence is spelt are decisions, and a decision made inside
/// the MCP layer is one no test below the transport can reach" — and `status`,
/// `wait`, `finish` and `cancel` all reach a caller through this one rendering.
/// `dispatch` and `follow_up` do not: they hand back a minted identifier and
/// never build a `DispatchStatus`, so they need a second seam, and the journeys
/// are what pin those.
///
/// **The spelling of the line lives in TWO places and nowhere else**: here, and
/// `NextCall` in `Tests/CoworkTests/NextCall.swift`. Test targets cannot import
/// one another, so a shared constant is not available; changing the wire format
/// means changing both, and there is no third.
@Suite
struct TheDirectiveIsAPureFunctionOfTheStateTests {
    private let id = DispatchID(value: "d_NEXT-CALL-RULE")
    /// Not 1. A turn number a build could reach by defaulting, guessing or
    /// hard-coding is a turn number that proves nothing about derivation.
    private let awaitedTurn = 4

    /// The four states that mean a worker may still move.
    private static let live: Set<String> = ["queued", "launching", "running", "awaiting_input"]
    /// The six endings. `needs_input` is in here, and it is the trap: its name
    /// says a person is wanted and its meaning is that the worker has gone.
    private static let terminal: Set<String> = ["succeeded", "failed", "cancelled",
                                                "timed_out", "needs_input", "blocked"]

    // MARK: The table, and that it covers everything

    @Test func `the table names every state the vocabulary holds and no other`() {
        let named = Self.live.union(Self.terminal)
        let held = Set(DispatchState.allCases.map(\.rawValue))

        #expect(named == held, """
        The count is read off `allCases` rather than written down, so a state \
        added later arrives here as a failure instead of as a silent default. \
        Named and not held: \(named.subtracting(held).sorted()). \
        Held and not named: \(held.subtracting(named).sorted()).
        """)
        #expect(Self.live.count == 4)
        #expect(Self.terminal.count == 6)
    }

    @Test(arguments: DispatchState.allCases)
    func `the table and isTerminal agree about every state`(_ state: DispatchState) {
        // Not a tautology and not a duplicate of the suite above: it asserts the
        // spec's own partition against the discriminator the design bets on. If
        // these two ever disagree, every other assertion in this file is
        // measuring the wrong thing, and this is the test that says so first.
        #expect(Self.terminal.contains(state.rawValue) == state.isTerminal,
                "\(state.rawValue) is on the wrong side of the line")
    }

    // MARK: A line when live

    @Test(arguments: ["queued", "launching", "running"])
    func `a dispatch that may still move is directed to wait`(_ named: String) throws {
        let state = try #require(DispatchState(rawValue: named))
        let rendered = status(state).rendered

        #expect(coworkStated(NextCall.key, in: rendered) == "\(NextCall.wait) id=\(id.value)", """
        A caller holding this reply has a worker running, a record it will never \
        look at again, and — without this line — no signal that either is true. \
        \(rendered)
        """)
    }

    @Test func `a session between turns is directed to reply, and to the turn it awaits`() throws {
        let state = try #require(DispatchState(rawValue: "awaiting_input"))
        let rendered = status(state, session: conversation).rendered

        #expect(coworkStated(NextCall.key, in: rendered)
                == "\(NextCall.reply) id=\(id.value) expected_turn_id=\(awaitedTurn)", """
        `reply` refuses without an expected turn and there is no `latest` \
        shortcut, so a directive that named only the identifier would be an \
        instruction a caller cannot carry out. \(rendered)
        """)
        #expect(coworkStated("awaiting-reply-to-turn", in: rendered) == "\(awaitedTurn)",
                "and the turn it names is the one the record already publishes. \(rendered)")
    }

    @Test(arguments: ["queued", "launching", "running", "awaiting_input"])
    func `a live directive names the dispatch it is about`(_ named: String) throws {
        // Derived, never guessed. Two dispatches are live at once in the
        // journeys; here it is enough that the line carries THIS record's
        // identifier rather than a constant, a placeholder or the last one seen.
        let state = try #require(DispatchState(rawValue: named))
        let other = DispatchStatus(
            id: DispatchID(value: "d_SOMEBODY-ELSE"), backend: "helper", task: "other work",
            workspace: nil, state: state, verdict: nil, containment: .pending,
            outputSettlement: .pending, output: nil,
            session: named == "awaiting_input" ? conversation : nil,
            standing: nil, continuation: nil)

        let mine = try #require(coworkStated(NextCall.key, in: status(
            state, session: named == "awaiting_input" ? conversation : nil).rendered))
        let theirs = try #require(coworkStated(NextCall.key, in: other.rendered))

        #expect(mine.contains(id.value))
        #expect(!mine.contains("d_SOMEBODY-ELSE"))
        #expect(theirs.contains("d_SOMEBODY-ELSE"))
        #expect(mine != theirs, "two records, two directives — never one shared answer")
    }

    // MARK: No line when finished — the half that has to be pinned hardest

    @Test(arguments: ["succeeded", "failed", "cancelled", "timed_out",
                      "needs_input", "blocked"])
    func `an ended dispatch says nothing about what to do`(_ named: String) throws {
        // The user chose silence over an explicit `next: nothing`, knowing that
        // absence then carries meaning. That choice makes this the ONLY defence
        // against a build that drops the directive entirely: from outside, a
        // dropped line and a finished job look identical, and the difference is
        // an agent waiting for ever on a worker that stopped.
        let state = try #require(DispatchState(rawValue: named))
        let rendered = status(state).rendered

        #expect(coworkStated(NextCall.key, in: rendered) == nil, """
        \(named) is an ending, and a directive that survives the ending it \
        describes has an agent waiting on a worker that finished. \(rendered)
        """)
    }

    @Test func `needs_input asks for a person and is still over`() throws {
        // The trap, on its own, because one underscore is the whole difference
        // and a build that keyed on the NAME rather than on `isTerminal` gets
        // this exactly backwards. Both are staged so the two answers can be
        // compared rather than merely asserted.
        let awaiting = try #require(DispatchState(rawValue: "awaiting_input"))
        let needing = try #require(DispatchState(rawValue: "needs_input"))

        let live = status(awaiting, session: conversation).rendered
        let gone = status(needing, session: conversation).rendered

        #expect(coworkStated(NextCall.key, in: live) != nil,
                "a worker still holding the pipe is answerable. \(live)")
        #expect(coworkStated(NextCall.key, in: gone) == nil, """
        `needs_input` is a worker that HAS GONE, and a `reply` directive here \
        would send an agent to talk to a process that exited minutes ago. \(gone)
        """)
        #expect(coworkStated(NextCall.key, in: live) != coworkStated(NextCall.key, in: gone),
                "one underscore apart, and they must not answer the same")
    }

    @Test func `an ending that still holds a session is over anyway`() throws {
        // A session record survives its ending — `blocked` and `needs_input`
        // both reach it mid-conversation, and `finish` commits `succeeded` on
        // one. A build that read "there is a session" as "a reply is possible"
        // would put a `reply` directive on all three.
        for named in ["succeeded", "needs_input", "blocked"] {
            let state = try #require(DispatchState(rawValue: named))
            let rendered = status(state, session: conversation).rendered
            #expect(coworkStated(NextCall.key, in: rendered) == nil,
                    "\(named) holds a conversation that is over. \(rendered)")
        }
    }

    // MARK: Staging

    private var conversation: LiveSession {
        LiveSession(driver: SessionDriver(identifier: "cowork-session-v1", version: "1"),
                    currentTurn: awaitedTurn, lastSuccessfulTurn: awaitedTurn - 1)
    }

    private func status(_ state: DispatchState, session: LiveSession? = nil) -> DispatchStatus {
        DispatchStatus(id: id, backend: "helper", task: "work", workspace: nil,
                       state: state, verdict: nil, containment: .pending,
                       outputSettlement: .pending, output: nil, session: session,
                       standing: nil, continuation: nil)
    }

    // MARK: Reading a line back

    /// The value of one `key: value` line, read only from the part of the
    /// rendering COWORK wrote.
    ///
    /// A copy of the journeys' `fact`, because the two test targets cannot share
    /// one — and it keeps the same cut for the same reason. `rendered` puts the
    /// worker's transcript last, under labelled banners; anything after the
    /// first banner is somebody else's bytes and can never be read as cowork's.
    private func coworkStated(_ key: String, in text: String) -> String? {
        let banners = ["\n--- stdout ---", "\n--- stderr ---"]
        let cut = banners.compactMap { text.range(of: $0)?.lowerBound }.min()
        let ours = text[text.startIndex..<(cut ?? text.endIndex)]
        for line in ours.split(separator: "\n", omittingEmptySubsequences: false) {
            guard let colon = line.firstIndex(of: ":"),
                  line[line.startIndex..<colon] == Substring(key) else { continue }
            var value = String(line[line.index(after: colon)...])
            if value.hasPrefix(" ") { value.removeFirst() }
            return value
        }
        return nil
    }

    /// The spelling, and the note that says where its twin lives.
    ///
    /// See `NextCall` in `Tests/CoworkTests/NextCall.swift` — that file carries
    /// the reasoning; this one carries the copy the unit target can compile.
    private enum NextCall {
        static let key = "next"
        static let wait = "wait"
        static let reply = "reply"
    }
}
