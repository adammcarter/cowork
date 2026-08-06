//: @use-case:dispatch.purge.an_age_cowork_cannot_read_is_refused_at_load
import Foundation
import Testing

/// The journey for `dispatch.purge.an_age_cowork_cannot_read_is_refused_at_load`.
///
/// `ttl_seconds` is refused at load like every other configuration value, and
/// it is the value where guessing is worst. Every other bad number leaves a
/// user running under a limit nobody chose; a bad AGE leaves them running under
/// one that DELETES, and there is nothing to read afterwards that says which
/// age was picked.
///
/// So `90d` is not ninety days, `"7776000"` is not seven million seconds, and a
/// negative is not zero. None of them is rounded to something shorter and none
/// of them is quietly ignored back to the ninety-day standing age — cowork
/// refuses to start.
///
/// Proving it needs a real process because the refusal happens BEFORE anything
/// is served, and "before" is the whole claim: a reader tested in isolation can
/// only show that a function threw. What the refusal SAYS travels on standard
/// error, which the shared client discards, so this suite proves the refusal and
/// the wording is pinned by `AnAgeIsAWholeNumberOfSecondsTests`.
@Suite
struct AnUnusableAgeStopsCoworkServingJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// What happened when a client tried to open a session against this age.
    private func serving(_ ttl: String) throws -> [Int: [String: Any]] {
        let file = stage.path("configuration-\(UUID().uuidString).toml")
        try (stage.backend("honest", running: try stage.script("honest", "true"))
            + retentionAged(ttl))
            .write(toFile: file, atomically: true, encoding: .utf8)
        return try ask([.initialize],
                       environment: ["COWORK_CONFIG": file,
                                     "COWORK_RECORDS": stage.path("dispatches")])
    }

    /// The same file with an age there is nothing wrong with. Without this the
    /// suite would pass on a build that refused every age ever written — which
    /// is what this build does today, because it has never heard of the key.
    @Test func `an age in whole seconds is served`() throws {
        #expect(canaryIsAbsent)
        let replies = try serving("\(standingAgeSeconds)")
        #expect(replies[1] != nil, """
        a handshake was never answered, so a file naming `ttl_seconds` in plain whole seconds \
        stops cowork starting.
        """)
        #expect(canaryIsAbsent)
    }

    @Test(arguments: [
        // An age that expired before it was set.
        "-1",
        // A duration grammar cowork never published. Read leniently as a bare
        // 90 this is ninety SECONDS, and every transcript on the machine goes
        // in the next sweep.
        "\"90d\"",
        // Seconds, quoted. The value is right and the shape is not, and a
        // reader that coerced it would be a reader that coerces the others.
        "\"7776000\"",
        // Whole seconds, so a fraction is a user who meant a different unit.
        "0.5",
        "7776000.0",
        "true",
    ])
    func `an age cowork cannot read stops it serving anything`(value: String) throws {
        #expect(canaryIsAbsent)
        let replies = try serving(value)
        #expect(replies.isEmpty, """
        `ttl_seconds = \(value)` was read as something rather than refused — the server \
        started, and it started holding an age nobody wrote against transcripts it deletes.
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.purge.an_age_cowork_cannot_read_is_refused_at_load
