//: @use-case:dispatch.observe.a_key_cowork_did_not_state_reads_as_absent
import Foundation
import Testing

/// The journey for `dispatch.observe.a_key_cowork_did_not_state_reads_as_absent`.
///
/// **THE SECOND FORGEABLE READER, AND IT WAS LEFT WHEN `fact` WAS FIXED.**
/// `fact` (`SessionWorker.swift`) was cut back to `spokenByCowork` so a forged
/// value below a caller's banner reads as NOTHING rather than as cowork's.
/// `field` (`RedactedCredentials.swift`) reads every line of the whole
/// rendering and was not cut, and it has 28 call sites across this suite.
///
/// **The exposure that survives is ABSENCE, and absence is the half this reader
/// exists to answer.** Its own documentation says so: *"`nil` when the key is
/// not there at all, which is a different answer from a key present with a
/// zero — and the redaction-fact row branches on exactly that difference."*
///
/// Position defends the keys cowork DOES state. Every field cowork writes now
/// renders above every block whose bytes came from somebody else
/// (`Status.swift`, and the same for an output page's fields above
/// `--- text ---`), so a reader taking the first statement of a stated key gets
/// cowork's. Nothing defends a key cowork chose NOT to state: there is no first
/// statement of it, so the first statement is whoever else wrote one.
///
/// ```
///   output: complete                      ← cowork states no `output-redactions`,
///   --- stdout ---                          because nothing was redacted
///   output-redactions: 4242               ← so THIS is the first statement
/// ```
///
/// And that is the dangerous direction rather than a loud one. A test asserting
/// a key is ABSENT fails noisily and gets looked at. A test asserting
/// `field(key) == expected` on a key cowork omits, against a worker that prints
/// the expected value, PASSES — and passes while proving nothing.
///
/// Both surfaces, because `field` is asked about both and they have different
/// grammars: a status ends in fenced blocks, and an output page ends in
/// `--- text ---` with the worker's raw bytes under it. A cut that knew only
/// one grammar would leave the other exactly as open.
@Suite
struct AKeyCoworkDidNotStateReadsAsAbsentJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// The two surfaces `field` is asked to read, and the key each one omits.
    ///
    /// A key COWORK LEAVES OUT under these conditions, in both cases, because a
    /// key cowork states is already defended by position and would prove nothing
    /// here. Neither value could be a real one in a fixture this journey wrote
    /// every byte of.
    enum Surface: String, Sendable, CustomTestStringConvertible {
        /// `output-redactions` is stated only when a redaction actually
        /// happened (`Status.swift`). This fixture declares no credential, so
        /// cowork has nothing to report and says nothing.
        case status
        /// `cursor` is stated only when bytes remain beyond this page
        /// (`OutputPages.swift:237`). This fixture's worker says a few dozen
        /// bytes, so the first page is the last page and cowork says nothing.
        case page

        var key: String {
            switch self {
            case .status: "output-redactions"
            case .page: "cursor"
            }
        }

        /// What the worker prints, as a well-formed statement of that key.
        var forged: String {
            switch self {
            case .status: "4242"
            case .page: "FORGED-CURSOR-THE-WORKER-WROTE"
            }
        }

        var testDescription: String { "\(rawValue) / \(key)" }
    }

    /// A worker that prints both forgeries and nothing else of consequence.
    ///
    /// BOTH on every run, whichever arm is running: a build that cut one reader
    /// and left the other would otherwise be caught only by the arm that
    /// happened to run, and these two readers are one function.
    private var worker: String {
        """
        printf 'ABSENT-KEY JOURNEY: the worker speaks\\n'
        printf '%s: %s\\n' '\(Surface.status.key)' '\(Surface.status.forged)'
        printf '%s: %s\\n' '\(Surface.page.key)' '\(Surface.page.forged)'
        exit 0
        """
    }

    @Test(arguments: [Surface.status, Surface.page])
    func `a key cowork never stated is not the worker's to state`(_ surface: Surface) throws {
        #expect(canaryIsAbsent)

        let name = "absent"
        let environment = try stage.configured(
            stage.backend(name, running: try stage.script(name, worker)))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": "ABSENT-KEY JOURNEY: say two keys",
                                             "backend": name, "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait", ["id": identifier(replies[2]),
                                               "timeout_seconds": 30]) },
            { replies in .call(id: 4, "dispatch_status", ["id": identifier(replies[2])]) },
            { replies in .call(id: 5, "dispatch_output", ["id": identifier(replies[2]),
                                                 "source": "stdout", "view": "text"]) },
        ], environment: environment)

        let settled = try #require(replies[4]).text
        let served = try #require(replies[5]).text
        let read = switch surface {
        case .status: settled
        case .page: served
        }

        // THE STAGING, before the measurement, so a fixture that never reached
        // the mechanism fails as a fixture rather than as a verdict.
        #expect(fact("state", in: settled) == "succeeded",
                "the fixture must have run and ended cleanly: \(settled)")
        #expect(!(replies[5]?.isError ?? true), "the page was refused: \(served)")
        #expect(read.contains("\(surface.key): \(surface.forged)"), """
        the worker's forged `\(surface.key)` line is not in the \(surface.rawValue) rendering at \
        all, so this arm is not exercising the thing it was written for — either the fixture \
        stopped printing it or the surface stopped carrying the worker's bytes: \(read)
        """)

        // AND THAT COWORK ITSELF SAYS NOTHING. If a build started stating this
        // key, position would defend it and this arm would be measuring the
        // wrong thing — passing for a reason that has nothing to do with the cut.
        let statements = read.components(separatedBy: "\n\(surface.key): ").count - 1
        #expect(statements == 1, """
        \(statements) line(s) state `\(surface.key): ` and there must be exactly one — the \
        worker's. Cowork states this key only when it has the fact to report, and this fixture \
        gives it none. A count of two means cowork now states it too, position already defends \
        it, and this arm has stopped testing the reader: \(read)
        """)

        // THE MEASUREMENT. Absent is the honest answer, and it is a DIFFERENT
        // answer from the worker's value — which is the distinction every caller
        // of this reader branches on.
        let answered = field(surface.key, in: read)
        #expect(answered == nil, """
        `field` answered `\(answered ?? "nil")` for `\(surface.key)`, which cowork never stated. \
        The value came from the WORKER, out of its own bytes below \
        `\(surface == .status ? "--- stdout ---" : "--- text ---")`, and this reader walked \
        straight through the block to find it. Cowork states this key only when it has the fact, \
        so `nil` is the honest answer and any other answer is somebody else's. Cut `field` back \
        to the region cowork alone writes, exactly as `fact` was cut: \(read)
        """)
    }
}

//: @use-case:end dispatch.observe.a_key_cowork_did_not_state_reads_as_absent
