import CoworkKit
import Foundation
import Testing

/// The vocabulary an endpoint ending is reported in.
///
/// `Verdict.Strength` has two cases and both are about a local process:
///
/// ```
///   declared         a worker wrote a statement cowork read from a file
///   exit_code_only   the process exited; that says it stopped, not that it
///                    worked
/// ```
///
/// An endpoint has neither. Borrowing `exit_code_only` would state something
/// cowork did not observe — there is no exit status anywhere in an HTTP reply —
/// and `declared` would put a provider's termination fact beside a worker's own
/// account of its work.
///
/// So a third word, naming the strongest evidence channel this worker kind
/// offers, exactly as `exit_code_only` names the CLI's:
///
/// ```
///   CLI        exitStatus == 0            → succeeded, exit_code_only
///   ENDPOINT   finish_reason == "stop"    → succeeded, finish_reason_only
/// ```
///
/// It is a vocabulary rather than a rule, so it is pinned here rather than in a
/// journey: the word has to exist and has to be distinguishable before anything
/// can be reported in it, and a suite that could only reach it by performing a
/// dispatch would be asking a live server what cowork's own words are.
@Suite
struct AnEndpointEndingHasAWordOfItsOwnTests {

    /// The wire word. Reached through the raw value rather than the case,
    /// because a case that does not exist is a file that does not compile, and
    /// this suite has to be able to run and say what is missing.
    private let endpointStrength = "finish_reason_only"

    @Test func `an endpoint ending has a strength that is neither of the two that exist`() throws {
        let strength = try #require(Verdict.Strength(rawValue: endpointStrength), """
        `\(endpointStrength)` is not a strength cowork has. An endpoint dispatch has no exit \
        status and no worker-authored statement, so every ending it reaches would have to \
        borrow a word for evidence nobody observed.
        """)

        #expect(strength != .declared, """
        an endpoint ending reads as a DECLARATION. `declared` means a worker wrote a statement \
        about its own work; a finish reason is a termination fact the provider emitted, and \
        naming it a declaration puts them in one word.
        """)
        #expect(strength != .exitCodeOnly, """
        an endpoint ending reads as an EXIT CODE. Nothing in an HTTP reply is a process exit \
        status, and `ProcessEndingEvidence` is literally an exit status and a signal flag.
        """)
    }

    @Test func `an ending stored under the endpoint strength is read back off the record`() throws {
        // The strength is written into every settled record and read back by
        // the store's decoder. A case the type knows and the coding does not is
        // a dispatch that ends correctly and cannot be reopened.
        let decoded = try JSONDecoder().decode(
            Verdict.Strength.self, from: Data("\"\(endpointStrength)\"".utf8))

        #expect(decoded.rawValue == endpointStrength)
    }

    @Test func `the strengths that already exist keep the words records were written with`() {
        // The control. Every settled record on every machine spells these two,
        // and a rename while adding a third would make yesterday's dispatches
        // unreadable rather than merely differently worded.
        #expect(Verdict.Strength.declared.rawValue == "declared")
        #expect(Verdict.Strength.exitCodeOnly.rawValue == "exit_code_only")
    }

    @Test(arguments: ["protocol_declared", "finish_reason", "endpoint", "stop",
                      "generation_completed", "answer_received", "FINISH_REASON_ONLY"])
    func `a word the design turned down is not a strength`(named: String) {
        // `protocol_declared` was the first proposal and was refused by name: a
        // finish reason is not a claim that the task was done, and a word ending
        // in `declared` would sit beside `declared` and be read as one. The rest
        // are the spellings three rounds of review floated and dropped.
        #expect(Verdict.Strength(rawValue: named) == nil, """
        `\(named)` is a strength. The vocabulary is closed on purpose — a caller branches on \
        these words, and a second spelling for one ending is a branch nobody wrote.
        """)
    }
}
