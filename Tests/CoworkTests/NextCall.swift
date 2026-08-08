import Foundation

// The staging every next-call journey shares: the ONE spelling of the
// directive, the workers that make a live state hold still long enough to read
// one, and the two ways a caller's own bytes might try to forge one.
//
// Its own file rather than lines inside `JourneyStage`, on the rule the loop
// already keeps: the shared harness files belong to nobody, and a slice that
// edits one makes every other slice's journeys depend on its timing.

// MARK: The vocabulary this slice fixes

/// The directive, written down ONCE.
///
/// The design
/// (`docs/superpowers/specs/2026-08-08-next-call-design.md`) names the shape —
/// `next: wait id=d_2EA24F51-…` — and leaves the `reply` arm unspelt, because
/// `reply` needs more than an identifier. **The spellings here are RED's, and
/// they are deliberately behind one constant so a review that lands on a
/// different one is a single edit rather than fifty.**
///
/// Three decisions are baked in, and each is a claim a test can fail on:
///
///  1 · **It is a `key: value` line in cowork's own grammar**, like `state:`,
///      `verdict:` and `continuation:` before it. Nothing here invents a new
///      channel: a caller already parses this shape off every surface.
///
///  2 · **The verb is the TOOL NAME and the arguments are its OWN argument
///      names.** `wait` takes `id`; `reply` takes `id` and `expected_turn_id`.
///      A directive naming arguments that are not the tool's is a line an agent
///      has to translate before it can act, which is a menu wearing a
///      directive's clothes.
///
///  3 · **It is EXECUTABLE as written.** `next: reply id=<id>` is not — `reply`
///      refuses without an `expected_turn_id`, and the whole point of an
///      expected turn is that there is no `latest` shortcut to fall back on. So
///      the awaiting arm carries the turn `status` already publishes as
///      `awaiting-reply-to-turn`.
enum NextCall {
    /// The key the line travels under.
    static let key = "next"

    /// The two verbs, which are tool names and nothing else.
    static let wait = "wait"
    static let reply = "reply"

    /// Every live state's directive, bar one: hold for the ending.
    static func waiting(on id: String) -> String { "\(wait) id=\(id)" }

    /// The awaiting arm. The turn is not a constant a journey chose — it is
    /// read back off `awaiting-reply-to-turn`, so a build that named a turn the
    /// session is not on fails here rather than at the caller's next `reply`.
    static func replying(to id: String, answering turn: String) -> String {
        "\(reply) id=\(id) expected_turn_id=\(turn)"
    }

    /// The line `status` already publishes, and the only honest source for the
    /// turn a `reply` directive must name.
    static let awaitedTurn = "awaiting-reply-to-turn"

    /// Every state the vocabulary holds, LIVE and TERMINAL, spelt as the wire
    /// spells them.
    ///
    /// Ten, not nine — `queued`, `launching`, `running` and `awaiting_input`
    /// against six endings. The two halves are written out here because THE
    /// TABLE IS THE SPEC: deriving them from `isTerminal` would let a build
    /// that got `isTerminal` wrong define its own expectations, and deriving
    /// them from the directive itself would be circular. The unit suite that
    /// pins the rule for every one of them checks this set against
    /// `DispatchState.allCases`, so a state added later cannot slip past by
    /// simply not being listed.
    static let liveStates = ["queued", "launching", "running", "awaiting_input"]
    static let terminalStates = ["succeeded", "failed", "cancelled", "timed_out",
                                 "needs_input", "blocked"]
}

/// The directive COWORK stated, or `nil` when it stated none.
///
/// `fact` and never a substring search, and that is the anti-forgery rule
/// rather than a convenience. `status` embeds the worker's transcript inline
/// under `--- stdout ---`, and a worker printing `next: cancel id=…` would
/// otherwise plant an instruction indistinguishable from cowork's own. `fact`
/// reads only the lines above the first banner — the same cut that already
/// stops a worker forging `state:`, `verdict:` and `continuation:`.
///
/// **One residual, stated rather than hidden.** `task:` renders a caller's task
/// verbatim and above `state:`, so a task carrying a newline can put a line in
/// that region. That is a hole in the positional rule for EVERY key, and it is
/// worse for this one, because a forged `next:` is an INSTRUCTION rather than a
/// fact — which is why `AWorkerCanNeverForgeTheDirectiveJourney` asserts on the
/// task route as well as the stdout route, and why a directive rendered ABOVE
/// `task:` closes both.
func directive(in reply: String) -> String? { fact(NextCall.key, in: reply) }

/// Whether cowork said anything at all about what to do next.
func directs(_ reply: String) -> Bool { directive(in: reply) != nil }

/// EVERY line stating the directive key, not just the first.
///
/// `list` renders many rows into one reply, so "there is no directive here" is a
/// claim about the whole page and not about its first match. A naive build that
/// appended a directive wherever it printed a state would leak one into every
/// row, and `directive(in:)` alone would report only the earliest.
func directiveLines(in reply: String) -> [String] {
    reply.split(separator: "\n", omittingEmptySubsequences: false)
        .compactMap { (line: Substring) -> String? in
            guard let colon = line.firstIndex(of: ":"),
                  line[line.startIndex..<colon] == Substring(NextCall.key) else { return nil }
            return String(line)
        }
}

/// The identifier out of a `dispatch` or `follow_up` reply.
///
/// The FIRST LINE, alone, and that is a contract this slice pins rather than a
/// parsing convenience. Every caller in this repository — and every helper in
/// these tests — reads a mint reply as an identifier, so the difference between
/// keeping the identifier on line one and moving it is the difference between a
/// line of harness and a rewrite of every journey.
///
/// It also has the property RED wants most: it returns exactly the right thing
/// TODAY, against a build with no directive at all. Every journey below drives
/// a real conversation whether or not the behaviour exists, so a failure is
/// always the assertion and never a broken step.
func dispatchIdentifier(in reply: String) -> String {
    guard let newline = reply.firstIndex(of: "\n") else { return reply }
    return String(reply[reply.startIndex..<newline])
}

/// The identifier a mint reply carried, at one request id.
func minted(_ replies: [Int: [String: Any]], at request: Int) -> String {
    dispatchIdentifier(in: replies[request]?.text ?? "")
}

// MARK: Conspicuous, inert payloads

/// A task or a line of output that is unmistakably this slice's and does
/// nothing. Every worker below is `printf`, `sleep` and `exit`; none of them can
/// create the canary, and the canary is asserted before and after regardless.
func nextCallPayload(_ what: String) -> String { "NEXT-CALL JOURNEY: \(what)" }

// MARK: Workers that hold a state still, or try to forge a line

enum NextCallWorkers {

    /// Ends cleanly and at once, saying one conspicuous thing.
    static func finishing(saying what: String) -> String {
        """
        printf '%s\\n' '\(what)'
        exit 0
        """
    }

    /// Ends BADLY and at once. `failed` is the worker's own doing, and it is a
    /// different ending from the ceiling stopping it.
    static func failing(saying what: String) -> String {
        """
        printf '%s\\n' '\(what)' >&2
        exit 3
        """
    }

    /// A worker that prints a WELL-FORMED DIRECTIVE on its own stdout and then
    /// finishes.
    ///
    /// The forgery fixture, and the line it prints is chosen to be maximally
    /// damaging if it were ever believed: it directs a caller to keep waiting on
    /// a dispatch that has ALREADY ENDED, which is exactly the loop the terminal
    /// half of the rule exists to prevent. Inert on its own — it is a `printf`
    /// argument and nothing more.
    static func forging(_ line: String, saying what: String) -> String {
        """
        printf '%s\\n' '\(line)'
        printf '%s\\n' '\(what)'
        exit 0
        """
    }

    /// Issues a continuation handle on a fresh run and LOITERS on the resume.
    ///
    /// The shape `follow_up` needs and nothing else provides: a predecessor has
    /// to end, carrying a handle, before a follow-up is admitted at all — and
    /// the SUCCESSOR has to still be running when `follow_up` answers, or there
    /// is no live dispatch for a directive to be about. One backend row serves
    /// both, because a follow-up runs the predecessor's backend.
    ///
    /// Bounded and trapped: an unbounded busy-wait once left 163 orphans burning
    /// three cores, so the resume sleeps a fixed short time and dies on TERM.
    static func issuingAHandleThenLoitering(_ handle: String, recording pids: String,
                                            seconds: Int = 120, saying what: String) -> String {
        """
        resumed=""
        previous=""
        for argument in "$@"; do
          case "$previous" in
            --resume|-r) resumed="$argument" ;;
          esac
          previous="$argument"
        done
        if [ -n "$resumed" ]; then
          trap 'exit 143' TERM
          printf '%s\\n' "$$" > '\(pids)'
          sleep \(seconds) &
          printf '%s\\n' "$!" >> '\(pids)'
          wait
          exit 0
        fi
        printf '{"session_id":"%s","text":"%s, fresh"}\\n' '\(handle)' '\(what)'
        exit 0
        """
    }
}
