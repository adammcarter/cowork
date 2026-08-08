//: @use-case:credential.source.preflight_runs_only_when_the_file_could_answer
import Foundation
import Testing

/// The journey for
/// `credential.source.preflight_runs_only_when_the_file_could_answer`.
///
/// Clause 13, and it has two halves that pull in opposite directions:
///
/// ```
///   PREFLIGHT EXISTS      so an operator learns at start-up rather than
///                         hours into a run
///   AND IT GRANTS         nothing. Permissions are established at EVERY
///                         resolution; a start-up check that authorised
///                         anything would be a check that expired silently
///   AND IT RUNS ONLY      when at least one loaded `env:NAME` returns absent
///                         from the launch environment, under the same
///                         empty-value rule used at resolution
/// ```
///
/// The gate is round one's finding 5 wearing a smaller hat: under this design's
/// precedence a name the environment already supplies can never reach the file,
/// so refusing service over that file would be a foot-gun — cowork declining to
/// start over a file it was never going to open.
@Suite
struct PreflightRunsOnlyWhenTheFileCouldAnswerJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test(arguments: ["untrusted", "oversized", "malformed"])
    func `a file that could answer and is faulty stops cowork serving`(fault: String) throws {
        // ALL THREE, not `untrusted` alone. Every fault journey in this slice
        // justifies planting its file mid-session on the claim that a fault at
        // START-UP is refused — and asserting that for one fault out of three
        // leaves the other two resting on an assumption of mine.
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        switch fault {
        case "untrusted":
            try stage.plantCredential(mode: 0o644)
        case "oversized":
            try stage.plantCredentialBytes(
                .credentialFile(ofExactly: CredentialSource.ceilingBytes + 1))
        default:
            try stage.plantCredentialFile("""
            \(CredentialPayload.reference)=\(CredentialPayload.fromFile)
            this line is neither comment, blank nor assignment
            """)
        }

        #expect(try handshakeAnswered(in: environment) == false, """
        cowork served on a station whose only source for a referenced credential is a \(fault) \
        file. An operator should learn that at start-up rather than hours into a run.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `one absent reference out of two is enough to run preflight`() throws {
        // THE GATE IS "AT LEAST ONE", and a station with a single reference
        // cannot tell that from "every one of them". Here the environment
        // supplies the first reference and not the second, so a build reading
        // the gate as `allSatisfy` skips preflight entirely and serves on a file
        // the second reference will fall straight through to.
        #expect(canaryIsAbsent)
        var environment = try stage.twoReferenceStation(port: CredentialSource.unreachablePort)
        environment[CredentialPayload.reference] = CredentialPayload.fromEnvironment
        try stage.plantCredential(mode: 0o644)

        #expect(try handshakeAnswered(in: environment) == false, """
        cowork served with one of its two references supplied by the environment and the other \
        absent. `\(CredentialPayload.secondReference)` can only come from a file another \
        account can read, and ONE absent reference is what runs preflight.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `two references both supplied by the environment skip preflight`() throws {
        // The control for the arm above, and the foot-gun it guards against:
        // neither name can ever reach the file, so the file's state is none of
        // cowork's business.
        #expect(canaryIsAbsent)
        var environment = try stage.twoReferenceStation(port: CredentialSource.unreachablePort)
        environment[CredentialPayload.reference] = CredentialPayload.fromEnvironment
        environment[CredentialPayload.secondReference] = CredentialPayload.fromEnvironment
        try stage.plantCredential(mode: 0o644)

        #expect(try handshakeAnswered(in: environment), """
        cowork refused to start over a credential file neither of its references could ever \
        reach.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a name the environment supplies never reaches the file`() throws {
        // Same untrusted file, same configuration — and cowork serves, because
        // the file could never have answered.
        #expect(canaryIsAbsent)
        var environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        environment[CredentialPayload.reference] = CredentialPayload.fromEnvironment
        try stage.plantCredential(mode: 0o644)

        #expect(try handshakeAnswered(in: environment), """
        cowork refused to start over a credential file it was never going to open. The launch \
        environment supplies this name, so under clause 2's precedence the file cannot answer \
        for it.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `an empty exported name is absent for preflight too`() throws {
        // The same empty-value rule used at resolution, and it must be the same
        // rule: a preflight that read an empty variable as "supplied" would skip
        // over exactly the station that is about to fall back to the file.
        #expect(canaryIsAbsent)
        var environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        environment[CredentialPayload.reference] = ""
        try stage.plantCredential(mode: 0o644)

        #expect(try handshakeAnswered(in: environment) == false, """
        an empty exported variable was read as the environment supplying the name, so preflight \
        skipped a file the run will fall straight through to.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a configuration referencing no credential is served whatever the file is`() throws {
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: CredentialSource.unreachablePort,
                                                      credential: nil)
        try stage.plantCredential(mode: 0o666)

        #expect(try handshakeAnswered(in: environment), """
        cowork refused to start over a credential file no configured backend could ever have \
        used. Nothing loaded refers to a credential at all.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `passing preflight grants nothing for the rest of the run`() throws {
        // The sharpest form of "the start-up check grants nothing" (clause 13,
        // and the measurement behind clause 12): the file is impeccable when
        // cowork starts and is loosened while it is serving. Trust is
        // re-established at EVERY resolution, so the dispatch after the change
        // must refuse.
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        try stage.plantCredential(mode: 0o600)

        #expect(try handshakeAnswered(in: environment), "the good file did not even start cowork")

        let answer = try credentialDispatchAfterPlanting({
            try FileManager.default.setAttributes([.posixPermissions: 0o644],
                                                  ofItemAtPath: self.stage.credentialFile.path)
        }, in: environment)

        #expect(answer.planting == nil, "\(String(describing: answer.planting))")
        #expect(outcomesNamed(in: answer.reply.text) == [CredentialSource.untrusted], """
        a file that passed preflight and was loosened afterwards resolved a credential anyway. \
        Authority lives at resolution; a start-up observation that outlived the state it \
        observed would be exactly the check the design refuses to make: \
        \(answer.reply.text.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end credential.source.preflight_runs_only_when_the_file_could_answer
