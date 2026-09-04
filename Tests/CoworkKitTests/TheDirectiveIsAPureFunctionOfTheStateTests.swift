@testable import CoworkKit
import Foundation
import Testing

/// The rule, for every state the vocabulary holds — including the two no
/// journey can catch.
///
/// Eight of the ten states can be reached over the wire against a real worker,
/// and the journeys reach them. `queued` and `launching` cannot: they are the
/// windows between a record being written and a worker being registered, and a
/// journey trying to catch one would be timing the machine. So they are pinned
/// here, where a state is a value rather than a race.
///
/// **What this suite does NOT decide, and it is most of the rule now.** Round
/// two moved the ending arm off the state entirely: `succeeded`, `failed`,
/// `cancelled` and `timed_out` direct to `output` when an established fact says
/// bytes remain, and say nothing when the transcript is whole. That is a
/// derivation from OUTPUT, not from `DispatchState`, and it belongs where the
/// fact is real —
/// `AnEndingDirectsToOutputOnlyWhenBytesRemainJourney`. A fixture assembling a
/// `RetainedOutput` here would be proving a rule against a completeness flag it
/// set itself. So the endings below carry no transcript at all, where nothing
/// remains to fetch by construction, and that is all this suite claims about
/// them.
///
/// **The table below IS the spec, written out rather than derived.** Asking
/// `isTerminal` what to expect would let a build with a wrong `isTerminal`
/// define its own expectations, and `isTerminal` is the discriminator the design
/// bets on. What IS derived is the table's COMPLETENESS: it is checked against
/// `DispatchState.allCases`, so a tenth state becoming an eleventh cannot slip
/// through by not being listed. Round one, finding 10 caught the design itself
/// calling ten states nine.
///
/// **The seam, named out loud, because RED does not usually get to pick one.**
/// This asserts on `DispatchStatus.rendered`. `Status.swift` says why in its own
/// words — "a decision made inside the MCP layer is one no test below the
/// transport can reach" — and `status`, `wait`, `finish` and `cancel` all reach
/// a caller through it. `dispatch`, `follow_up` and `reply` do not: they answer
/// from `main.swift` and are pinned by journeys instead.
///
/// **The spelling of the line lives in TWO places and nowhere else**: here, and
/// `NextCall` in `Tests/CoworkTests/NextCall.swift`. Test targets cannot import
/// one another, so a shared constant is not available.
@Suite
struct TheDirectiveIsAPureFunctionOfTheStateTests {
    private let id = DispatchID(value: "d_NEXT-CALL-RULE")
    /// Not 1. A turn a build could reach by defaulting or hard-coding proves
    /// nothing about derivation.
    private let awaitedTurn = 4

    /// The four states that mean a worker may still move.
    private static let live: Set<String> = ["queued", "launching", "running", "awaiting_input"]
    /// The six endings. `needs_input` is in here, and it is the trap: its name
    /// says a person is wanted and its meaning is that the worker has gone.
    private static let terminal: Set<String> = ["succeeded", "failed", "cancelled",
                                                "timed_out", "needs_input", "blocked"]
    /// The three live states that name a call. `awaiting_input` is live and
    /// names NONE — round one, findings 4 and 8: `reply` needs a message only a
    /// person can supply and an `expected_turn_id` it refuses without, so a
    /// directive there would be an instruction no agent could carry out.
    ///
    /// **`running` names one only while its worker is not waiting on the
    /// caller.** A worker stopped on `ask_parent` is still `running`, and the
    /// directive is withheld there for the identical reason `awaiting_input`
    /// withholds it: the answer is a message only the caller can compose. That
    /// is not a state, so it cannot be a row in this table — the fixtures below
    /// carry no worker conversation, so `running` names `dispatch_wait` here and
    /// always will. The other arm is
    /// `AWorkersWordsReachWhoeverDispatchedItTests`, and the two must be read
    /// together.
    private static let directed: Set<String> = ["queued", "launching", "running"]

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
        #expect(Self.directed.isSubset(of: Self.live),
                "a state that names a call is a state where something can still move")
    }

    @Test(arguments: DispatchState.allCases)
    func `the table and isTerminal agree about every state`(_ state: DispatchState) {
        // Not a duplicate of the suite above: it asserts the spec's own
        // partition against the discriminator the design bets on. If these two
        // disagree, every other assertion here is measuring the wrong thing, and
        // this is the test that says so first.
        #expect(Self.terminal.contains(state.rawValue) == state.isTerminal,
                "\(state.rawValue) is on the wrong side of the line")
    }

    // MARK: A call when one advances the dispatch

    @Test(arguments: ["queued", "launching", "running"])
    func `a dispatch that may still move names wait`(_ named: String) throws {
        let state = try #require(DispatchState(rawValue: named))
        let rendered = status(state).rendered

        #expect(directiveLine(in: rendered)
                == #"{"tool":"dispatch_wait","arguments":{"id":"\#(id.value)"}}"#, """
        A caller holding this reply has a worker running, a record it will never \
        look at again, and — without this line — no signal that either is true. \
        One canonical serialisation, because round one finding 8 is right that \
        `next: <tool> key=value` is not a grammar. \(rendered)
        """)
        #expect(coworkStated(NextCall.about, in: rendered) == id.value,
                "and the dispatch it is about is named beside it. \(rendered)")
    }

    @Test func `the directive is the first line of the rendering and never merely present`()
        throws
    {
        // The positional rule, at the seam. A caller's own task is rendered
        // above `state:`, so "somewhere in the reply" is a position an attacker
        // reaches and "first" is not. A build that appended the directive after
        // its other fields satisfies every assertion above and none of the
        // protocol's actual guarantee.
        let rendered = status(try #require(DispatchState(rawValue: "running"))).rendered
        let first = rendered.split(separator: "\n", omittingEmptySubsequences: false).first

        #expect(first?.hasPrefix("\(NextCall.key): ") == true, """
        FIRST LINE, absolutely — not "above the stdout fence", because a task is \
        rendered above that fence too. \(rendered)
        """)
    }

    @Test(arguments: ["queued", "launching", "running"])
    func `a directive names the dispatch it is about`(_ named: String) throws {
        let state = try #require(DispatchState(rawValue: named))
        let other = DispatchStatus(
            id: DispatchID(value: "d_SOMEBODY-ELSE"), backend: "helper", task: "other work",
            workspace: nil, state: state, verdict: nil, containment: .pending,
            outputSettlement: .complete, output: nil, session: nil,
            standing: nil, continuation: nil)

        let mine = try #require(directiveLine(in: status(state).rendered))
        let theirs = try #require(directiveLine(in: other.rendered))

        #expect(mine.contains(id.value) && !mine.contains("d_SOMEBODY-ELSE"))
        #expect(theirs.contains("d_SOMEBODY-ELSE"))
        #expect(mine != theirs, "two records, two directives — never one shared answer")
    }

    // MARK: A live state that names no call at all

    @Test func `awaiting_input states a requirement and names no call`() throws {
        // Live, and still no directive — which is why the carrier rule cannot be
        // `!isTerminal` either. `reply` needs a message only a person can
        // supply, so a continuation needing a fact from outside cowork is not a
        // `next:` at all. It is its own statement.
        let state = try #require(DispatchState(rawValue: "awaiting_input"))
        let rendered = status(state, session: conversation).rendered

        #expect(state.isTerminal == false, "the staging holds: it is live")
        #expect(directiveLine(in: rendered) == nil, """
        A directive here would be an instruction an agent must either invent an \
        answer for, send empty, or disobey. \(rendered)
        """)
        #expect(coworkStated(NextCall.awaitingInput, in: rendered) != nil, """
        But not silence. A live worker holding the pipe with nothing said is the \
        stranding this slice exists to end. \(rendered)
        """)
    }

    // MARK: An ending with nothing left to fetch

    @Test(arguments: ["succeeded", "failed", "cancelled", "timed_out",
                      "needs_input", "blocked"])
    func `an ending with no transcript to fetch names no call`(_ named: String) throws {
        // Settlement `complete` and no output at all: cowork has established
        // that nothing is coming, so nothing remains to fetch by construction.
        // This is the ONLY ending case this suite claims — the interesting one,
        // where a transcript was truncated and `output` is named, needs a real
        // worker and lives in the journey.
        let state = try #require(DispatchState(rawValue: named))
        let rendered = status(state).rendered

        #expect(directiveLine(in: rendered) == nil, """
        \(named) with nothing to fetch. A directive that survives the ending it \
        describes has an agent waiting on a worker that finished. \(rendered)
        """)
    }

    @Test func `needs_input asks for a person and is still over`() throws {
        // The trap, on its own, because one underscore is the whole difference
        // and a build keyed on the NAME rather than on `isTerminal` gets it
        // exactly backwards. Both are staged so the answers can be compared.
        let awaiting = try #require(DispatchState(rawValue: "awaiting_input"))
        let needing = try #require(DispatchState(rawValue: "needs_input"))

        let live = status(awaiting, session: conversation).rendered
        let gone = status(needing, session: conversation).rendered

        #expect(coworkStated(NextCall.awaitingInput, in: live) != nil,
                "a worker still holding the pipe is waiting for somebody. \(live)")
        #expect(coworkStated(NextCall.awaitingInput, in: gone) == nil, """
        `needs_input` is a worker that HAS GONE, and reporting it as awaiting \
        input would send an agent to fetch an answer for a process that exited \
        minutes ago. \(gone)
        """)
        #expect(directiveLine(in: live) == nil && directiveLine(in: gone) == nil,
                "and neither names a call, for two entirely different reasons")
    }

    @Test func `an ending that still holds a session is over anyway`() throws {
        // A session record survives its ending — `blocked` and `needs_input`
        // both reach one mid-conversation, and `finish` commits `succeeded` on
        // one. A build reading "there is a session" as "a reply is possible"
        // would state a requirement on all three.
        for named in ["succeeded", "needs_input", "blocked"] {
            let state = try #require(DispatchState(rawValue: named))
            let rendered = status(state, session: conversation).rendered
            #expect(directiveLine(in: rendered) == nil,
                    "\(named) holds a conversation that is over. \(rendered)")
            #expect(coworkStated(NextCall.awaitingInput, in: rendered) == nil,
                    "and nothing is waiting for anybody. \(rendered)")
        }
    }

    // MARK: Staging

    private var conversation: LiveSession {
        LiveSession(driver: .coworkSessionV1,
                    currentTurn: awaitedTurn, lastSuccessfulTurn: awaitedTurn - 1)
    }

    private func status(_ state: DispatchState, session: LiveSession? = nil) -> DispatchStatus {
        DispatchStatus(id: id, backend: "helper", task: "work", workspace: nil,
                       state: state, verdict: nil, containment: .pending,
                       // `complete` and no output: cowork established that
                       // nothing is coming. `pending` would mean a transcript is
                       // still arriving, which is a live fact wearing a terminal
                       // state's clothes and not what these arms are about.
                       outputSettlement: .complete, output: nil, session: session,
                       standing: nil, continuation: nil)
    }

    // MARK: Reading it back

    /// The directive payload, read from LINE ONE and nowhere else.
    ///
    /// Compared as text here rather than decoded, because the unit target has no
    /// business owning a second JSON reader — the journeys decode and compare
    /// structurally, which is where key ordering could bite. What this asserts
    /// is the position and the canonical form.
    private func directiveLine(in text: String) -> String? {
        guard let first = text.split(separator: "\n", omittingEmptySubsequences: false).first,
              first.hasPrefix("\(NextCall.key): ") else { return nil }
        return String(first.dropFirst(NextCall.key.count + 2))
    }

    /// The value of one `key: value` line COWORK wrote — above the first
    /// transcript banner, which is where its own fields live.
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

    /// The spelling, and where its twin lives.
    ///
    /// See `NextCall` in `Tests/CoworkTests/NextCall.swift` — that file carries
    /// the reasoning; this one carries the copy the unit target can compile.
    private enum NextCall {
        static let key = "next"
        static let about = "next-for"
        static let awaitingInput = "awaiting-input"
    }
}
