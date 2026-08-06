@testable import CoworkKit
import Foundation
import Testing

/// `retention.ttl_seconds`, read the way every other configured number is read.
///
/// ```
///   ttl_seconds   an unsigned integer, with the unit in its name
///   absent        ninety days — a machine that made no choice, never a
///                 machine that chose to keep everything for ever
///   unparseable   REFUSED AT LOAD, never rounded to something shorter
/// ```
///
/// The last line is the one worth a suite. Every other value in this file is
/// refused where it was written, for the reason ADR 019 clause 9 gives: a user
/// who wrote something meant something, and cowork guessing which would leave
/// them running under a limit nobody chose. An age is the value where guessing
/// is worst, because guessing SHORT deletes transcripts the user meant to keep
/// and there is nothing to read afterwards that says so.
///
/// Every test loads the coherent file first. Without that, a build that refused
/// every `[retention]` table — which is exactly what this build does today,
/// because `ttl_seconds` is not in the closed schema — would pass every refusal
/// arm while having no age policy at all.
@Suite
struct AnAgeIsAWholeNumberOfSecondsTests {

    private func read(_ text: String) throws -> Configuration {
        try Configuration.read(try CoworkTOML.read(text))
    }

    private func aged(_ ttl: String) -> String {
        """
        [cli.x]
        executable = "/bin/sh"
        args = ["-c", "work"]
        task_delivery = "stdin_raw"

        [retention]
        live_bytes_per_source = 262144
        live_bytes_total = 1048576
        sealed_bytes_total = 67108864
        ttl_seconds = \(ttl)
        """
    }

    /// Ninety days, written out. What a machine that names no age runs under.
    private var coherent: String { aged("7776000") }

    @Test func `an age in whole seconds is configuration cowork reads`() throws {
        #expect(throws: Never.self) { try read(coherent) }
    }

    @Test func `a file that names no age is still a file cowork reads`() throws {
        // Absent is the common case and has to stay one. A build that made
        // `ttl_seconds` required would break every configuration written before
        // the key existed.
        #expect(throws: Never.self) {
            try read("""
            [cli.x]
            executable = "/bin/sh"
            args = ["-c", "work"]
            task_delivery = "stdin_raw"
            """)
        }
    }

    @Test(arguments: [
        // Unsigned. A negative age is an age that expired before it was set.
        "-1",
        // Whole seconds. A fraction is a user who meant a different unit.
        "0.5",
        "90.0",
        // A number, not a word — and not a duration grammar cowork never
        // published. `90d` and `"90 days"` are both somebody expecting a parser
        // that is not there, and reading either as a bare 90 SECONDS is the
        // exact rounding-to-something-shorter this refuses.
        "\"7776000\"",
        "\"90d\"",
        "true",
        // Larger than the platform's own integer.
        "99999999999999999999",
    ])
    func `an age cowork cannot read as seconds is refused where it was written`(
        value: String
    ) throws {
        #expect(throws: Never.self) { try read(coherent) }
        #expect(throws: (any Error).self, """
        `ttl_seconds = \(value)` loaded. an age cowork guessed at is one it will delete \
        transcripts on, and the user has nothing to read afterwards that says which age it \
        chose.
        """) {
            try read(aged(value))
        }
    }

    @Test func `an age of zero is refused rather than read as delete everything`() throws {
        // The one gap the spec called out by name as where a wrong guess ships
        // silent destruction — and then nobody wrote the test for it, so the
        // behaviour shipped correct and unguarded.
        //
        // Zero is a legal unsigned integer, so the parser has no reason to
        // object. It is refused because a bound that bounds nothing is a
        // configuration mistake, not an instruction: read as an age, `0` means
        // every transcript is already older than its limit, and the first sweep
        // takes the lot. Rounding it UP to the ninety-day default would be just
        // as wrong in the other direction — cowork would be honouring a number
        // the user never wrote.
        #expect(throws: Never.self) { try read(coherent) }
        #expect(throws: (any Error).self, """
        `ttl_seconds = 0` loaded. an age of zero makes every transcript ever sealed \
        older than its limit, so the next sweep deletes all of them — and the user who \
        typed it was far likelier to mean `disabled`.
        """) {
            try read(aged("0"))
        }
    }

    @Test func `an age nobody spelled is not a key the schema opens`() throws {
        // A misspelt age takes effect as silence, which here is silence meaning
        // ninety days — the closed schema exists for exactly this.
        #expect(throws: Never.self) { try read(coherent) }
        #expect(throws: (any Error).self) {
            try read("""
            [retention]
            live_bytes_per_source = 262144
            live_bytes_total = 1048576
            sealed_bytes_total = 67108864
            ttl_second = 7776000
            """)
        }
    }
}
