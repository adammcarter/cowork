//: @use-case:credential.source.the_process_environment_wins_silently
import Foundation
import Testing

/// The journey for `credential.source.the_process_environment_wins_silently`.
///
/// **THE ORDER REVERSED ON 2026-09-03 AND THIS ROW MOVED WITH IT.** ADR 032
/// clause 2 gave the environment the higher precedence and stated the exposure
/// it accepted: a stale but still-valid exported credential shadows the file's
/// correct one, authorises against the wrong account, and produces no rejection
/// anywhere to reveal it. That is precisely what happened — a key set once with
/// `launchctl setenv`, in no shell profile, beat the working one its owner had
/// written into the file, and every dispatch failed naming the ENVIRONMENT
/// VARIABLE as its source, which reads as the file being wrong.
///
/// So the row pins both halves, with the first half turned over:
///
/// ```
///   THE FILE WINS             the written value travels; the exported one does
///                             not, and the fallback is kept for a name the
///                             file does not carry
///   AND COWORK SAYS NOTHING   no rendering, no record and no refusal states
///                             which source answered, or that they disagreed
/// ```
///
/// The second half is unchanged and is the one a later reader will be tempted
/// to improve away.
///
/// Clause 20 is the same fact seen from identity's side: a fingerprint,
/// configuration digest or capability row carries the credential REFERENCE, and
/// which source answered does not enter any of them.
@Suite
struct TheProcessEnvironmentWinsSilentlyJourney {
    private let stage: JourneyStage
    private let endpoint: StubEndpoint

    init() throws {
        stage = try JourneyStage()
        endpoint = try StubEndpoint(stage, named: "precedence",
                                    replying: completionResponse(
                                        saying: CredentialPayload.answer))
        try endpoint.start()
    }

    @Test func `the file's value wins over an exported one`() throws {
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        var environment = try stage.credentialStation(port: endpoint.port)
        environment[CredentialPayload.reference] = CredentialPayload.fromEnvironment
        try stage.plantCredential()

        let answer = try credentialDispatch(in: environment)

        #expect(!answer.reply.isError, "\(answer.reply.text.prefix(400))")
        #expect(endpoint.request["Authorization"]
            == "Bearer \(CredentialPayload.fromFile)", """
        an exported value was used while the credential file held one. The file is the one \
        place a person edits on purpose, and a key a launcher exported once — invisible in \
        every dotfile — must not silently beat it: \(endpoint.request.summary)
        """)
        #expect(!endpoint.received.contains(CredentialPayload.fromEnvironment), """
        the exported value reached the wire as well as the file's: \
        \(endpoint.request.summary)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `nothing states which source answered`() throws {
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        var environment = try stage.credentialStation(port: endpoint.port)
        environment[CredentialPayload.reference] = CredentialPayload.fromEnvironment
        try stage.plantCredential()

        let answer = try credentialDispatch(in: environment)
        let store = everythingUnder(environment["COWORK_RECORDS"] ?? "")

        #expect(!coworkStates("credential-source", in: answer.status), """
        the dispatch's rendering says which source answered. Clause 2 accepted the silent \
        override on purpose; a build that reports the source has changed the decision rather \
        than implemented it: \(answer.status.prefix(600))
        """)
        #expect(!answer.status.contains(stage.credentialFile.path), """
        the rendering names the credential file. The record carries the credential REFERENCE \
        (clause 20), and a path is a statement about where a value came from: \
        \(answer.status.prefix(600))
        """)
        #expect(!store.contains(CredentialPayload.fromEnvironment)
                && !store.contains(CredentialPayload.fromFile), """
        a resolved credential reached the store. Diagnostics and records are sinks a secret may \
        not enter, whichever source answered.
        """)
        #expect(!store.contains(stage.credentialFile.path), """
        the credential file's path was written into the store. The file is read and never \
        copied into a record, transcript or capability row (clause 19).
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `an empty exported variable falls through to the file`() throws {
        // The empty-value rule, unchanged from `EnvironmentCredentials`: a
        // variable somebody meant to set and did not is not a credential. It is
        // also the rule preflight is gated on (clause 13), so the two must agree.
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        var environment = try stage.credentialStation(port: endpoint.port)
        environment[CredentialPayload.reference] = ""
        try stage.plantCredential()

        let answer = try credentialDispatch(in: environment)

        #expect(!answer.reply.isError, """
        an empty exported variable shadowed the file, so cowork sent an empty bearer token or \
        refused over a variable nobody set: \(answer.reply.text.prefix(400))
        """)
        #expect(endpoint.request["Authorization"] == "Bearer \(CredentialPayload.fromFile)", """
        an empty variable was treated as a value the environment supplies: \
        \(endpoint.request.summary)
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end credential.source.the_process_environment_wins_silently
