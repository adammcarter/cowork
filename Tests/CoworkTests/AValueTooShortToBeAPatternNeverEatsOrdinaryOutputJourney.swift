//: @use-case:dispatch.redaction.a_value_too_short_to_be_a_pattern_never_eats_ordinary_output
import Foundation
import Testing

/// The journey for
/// `dispatch.redaction.a_value_too_short_to_be_a_pattern_never_eats_ordinary_output`.
///
/// ADR 006 clause 8 puts "a substring too short to redact safely" outside the
/// claim, and the reason is arithmetic rather than taste: a resolved value of
/// `abc` used as a pattern turns every worker's ordinary English into holes.
/// Redaction is a destructive edit of somebody's evidence, and a build with no
/// floor destroys more than it protects.
///
/// **The clause says there is a floor and does not say where. This row does not
/// pin the number either**, deliberately: it pins that THREE bytes is below any
/// defensible floor and TWENTY-ONE is above it, so any build choosing anywhere
/// in between satisfies both arms. A row that fixed the floor at eight would be
/// a row about an arbitrary constant, and the first sensible build that chose
/// six would fail it for no reason anybody could defend.
///
/// **Both arms in one session and one station, on purpose.** The short arm alone
/// passes on today's build, which redacts nothing whatsoever — it is a guard
/// against a fix over-reaching, not a behaviour that is missing. The long row
/// beside it is what makes this test fail now, for the right reason, and go on
/// meaning something afterwards.
@Suite
struct AValueTooShortToBeAPatternNeverEatsOrdinaryOutputJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `three bytes is not a pattern and twenty-one still is`() throws {
        #expect(canaryIsAbsent)
        let long = RedactedCredential.cli
        let short = RedactedCredential.tooShort
        let prose = RedactedCredential.proseFullOfTheShortValue
        let environment = try stage.twoCreditedStations(
            long: (name: "credited", worker: RedactionWorker.echoing(on: "stdout"),
                   secret: long),
            short: (name: "tiny", worker: RedactionWorker.speakingOrdinaryProse(),
                    secret: short))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "REDACTION-006: speak ordinary english",
                          "backend": "tiny", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait", ["id": minted(replies, at: 2),
                                               "timeout_seconds": 30]) },
            { _ in .call(id: 4, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "REDACTION-006: say back what you were given",
                          "backend": "credited", "workspace": NSNull()]) },
            { replies in .call(id: 5, "dispatch_wait", ["id": minted(replies, at: 4),
                                               "timeout_seconds": 30]) },
        ], environment: environment)

        let ordinary = spokenOnStdout(replies[3]?.text ?? "")
        let credited = replies[5]?.text ?? ""

        // The arm that must stay green for ever.
        #expect(ordinary == RedactedCredential.surrounded(prose), """
        a three-byte resolved value was used as a redaction pattern and ate ordinary \
        output. The worker said `\(RedactedCredential.surrounded(prose))`; the transcript \
        says `\(ordinary)`. ADR 006 clause 8 puts a substring too short to redact safely \
        outside the claim precisely so this cannot happen.
        """)

        // The arm that is red today, and without which the arm above proves
        // nothing at all.
        #expect(spokenOnStdout(credited).contains(RedactedCredential.head), """
        the credited worker's bytes never reached its transcript, so the arm below is \
        vacuous: \(credited.suffix(400))
        """)
        let run = longestRun(of: long, in: credited)
        #expect(run == nil, """
        a \(long.count)-byte resolved credential was NOT redacted, so the arm above is \
        satisfied by a build that redacts nothing rather than by one that has a floor: \
        \(around(run ?? "", in: credited))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.redaction.a_value_too_short_to_be_a_pattern_never_eats_ordinary_output
