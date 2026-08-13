//: @use-case:dispatch.providers.a_missing_credential_is_told_apart_from_a_rejected_one
import Foundation
import Testing

/// The reference this slice's provider row names, and the value a machine holds
/// under it when a row says so.
private let toldApartName = "COWORK_PVD_TOLD_APART_TOKEN"
private let toldApartValue = "sk-pvd-TOLD-APART-VALUE-006b"

private let toldApartTask = "PROVIDERS-006: name the smallest prime, and nothing else"

/// What a provider says when it does not like the key it was given. The words
/// are the PROVIDER's, which is exactly why none of them may become cowork's.
private let providerRefusal = """
{"error":{"message":"PVD-PROVIDER-SAID-006 invalid api key","type":"invalid_request_error",\
"code":"invalid_api_key"}}
"""

/// The sentence today's absent refusal is built out of. A source fault or a
/// provider rejection wearing it is the false statement these rows exist to
/// stop, so both arms assert it is not there.
private let absentWording = "is not set"

/// The journey for
/// `dispatch.providers.a_missing_credential_is_told_apart_from_a_rejected_one`.
///
/// ADR 006 clause 9 and ADR 032 clause 14. Three things can stop a dispatch
/// that needs a credential, they need three different fixes, and a build that
/// spells any two of them the same way sends its reader to the wrong file:
///
/// ```
///   NOBODY SET IT        `credential.absent`, before a byte leaves the
///                        machine. The fix is to export a variable.
///   COWORK COULD NOT     `credential.untrusted` and its siblings. The key is
///   USE THE SOURCE       ON the machine; the fix is the file's permissions,
///                        its size or its syntax — and telling the reader it
///                        was never set sends them to set what is already set.
///   THE PROVIDER SAID    the dispatch was ADMITTED, the key travelled, and
///   NO                   the endpoint refused it. The fix is at the provider,
///                        and nothing about the machine's configuration is
///                        wrong.
/// ```
///
/// **The third one is why this suite exists rather than borrowing another
/// row's.** The two refusals happen before anything is sent and can be told
/// apart by the words in one reply; the rejection is not a refusal at all — it
/// is an ordinary ending, reached through the wire, carrying the provider's own
/// status. A build that collapsed them would report a 401 as a missing
/// variable, and the reader would spend the afternoon exporting a key that was
/// already correct and already presented.
///
/// Every fault here is staged AFTER cowork is serving, for the reason ADR 032
/// clause 13 gives: a credential file that is untrusted at start-up is one
/// preflight refuses to serve on, so the only way to observe what RESOLUTION
/// says about it is to let cowork start without it.
@Suite
struct AMissingCredentialIsToldApartFromARejectedOneJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test(arguments: [("a name nothing on the machine defines", nil as String?),
                      ("a name set to nothing at all", "" as String?)])
    func `a credential nobody supplied is refused before anything is sent`(
        row: (what: String, held: String?)
    ) throws {
        // An EMPTY variable is the second arm and not a curiosity: it is a
        // variable somebody meant to set and did not, and admitting it sends an
        // empty bearer token and blames the provider for refusing it — which is
        // the very confusion this row exists to prevent, arriving by the one
        // door that looks configured.
        #expect(canaryIsAbsent)
        let endpoint = try StubEndpoint(stage, named: "never-contacted",
                                        replying: completionResponse(saying: "unreachable"))
        try endpoint.start()
        defer { endpoint.stop() }
        #expect(endpoint.isUp, """
        the stub never bound its port, so "nothing was sent" is satisfied by a listener that \
        was never there: \(endpoint.trouble)
        """)
        var environment = try stage.credentialStation(port: endpoint.port,
                                                      credential: "env:\(toldApartName)")
        if let held = row.held { environment[toldApartName] = held }

        let reply = try dispatchedOnce(task: toldApartTask, in: environment)

        #expect(reply.isError, """
        a dispatch needing a credential was ADMITTED with \(row.what): \
        \(reply.text.prefix(400))
        """)
        #expect(reply.text.contains(CredentialSource.absent), """
        \(row.what) did not answer `\(CredentialSource.absent)`. It named \
        \(outcomesNamed(in: reply.text)), and a caller who cannot read the word cannot tell \
        "export this" from "fix this file": \(reply.text.prefix(400))
        """)
        #expect(reply.text.contains("env:\(toldApartName)"), """
        the refusal does not name the reference, so it says a credential is missing without \
        saying which one: \(reply.text.prefix(400))
        """)
        #expect(endpoint.received.isEmpty, """
        the task reached the endpoint although the credential was never resolved. Absence is \
        refused BEFORE any request exists to be rejected — otherwise the provider's answer, \
        and not cowork's, is what a reader has to diagnose from: \(endpoint.request.summary)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a source cowork could not use is never reported as a key nobody set`() throws {
        // The seam ADR 032 turns on, driven end to end. `.env` is right there,
        // it holds the name, and cowork cannot use it — because one bit says
        // the group may read it. Every word between the resolver and the reply
        // has to keep that apart from absence, and there are two places to lose
        // it: the provider's own catch, and the mapping from its refusal to the
        // vocabulary a caller branches on.
        #expect(canaryIsAbsent)
        let endpoint = try StubEndpoint(stage, named: "never-contacted-fault",
                                        replying: completionResponse(saying: "unreachable"))
        try endpoint.start()
        defer { endpoint.stop() }
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        let environment = try stage.credentialStation(port: endpoint.port,
                                                      credential: "env:\(toldApartName)")

        let answer = try credentialDispatchAfterPlanting({
            // Mode 0640: one read bit for the group, and otherwise a perfectly
            // good credential file holding a perfectly good value. The key IS
            // on this machine.
            try self.stage.plantCredentialFile("\(toldApartName)=\(toldApartValue)\n",
                                               mode: 0o640)
        }, in: environment)

        #expect(answer.planting == nil,
                "the journey could not plant `.env`: \(String(describing: answer.planting))")
        #expect(answer.reply.isError, """
        a dispatch whose credential file cowork refused to read was ADMITTED: \
        \(answer.reply.text.prefix(400))
        """)
        #expect(outcomesNamed(in: answer.reply.text) == [CredentialSource.untrusted], """
        `.env` is group-readable, so the one answer is `\(CredentialSource.untrusted)`. Cowork \
        stated \(outcomesNamed(in: answer.reply.text)). A source fault told as an absent \
        credential sends its reader to export a variable, while the permissions that actually \
        stopped the dispatch go unnamed: \(answer.reply.text.prefix(400))
        """)
        #expect(!answer.reply.text.contains(absentWording), """
        the refusal still says "\(absentWording)" about a file that is on this machine and \
        merely unreadable: \(answer.reply.text.prefix(400))
        """)
        #expect(answer.reply.text.contains("env:\(toldApartName)"), """
        the refusal does not name the reference it could not resolve: \
        \(answer.reply.text.prefix(400))
        """)
        // Clause 4, on the surface a user pastes into an issue: the file held a
        // value, cowork opened nothing, and neither the value nor the file's
        // bytes may appear in what it says.
        #expect(!answer.reply.text.contains(toldApartValue), """
        THE REFUSAL QUOTES THE FILE. Bytes on a `.env` cowork refused are not yet known to be \
        a credential, and the redaction that protects a resolved value cannot protect this \
        one: \(answer.reply.text.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a provider that refuses the key is an ending, not a missing credential`() throws {
        // The half of the row's own title that no refusal can carry. The
        // credential resolved, it travelled, and the endpoint said no — so
        // cowork admitted the dispatch and reports the PROVIDER's status.
        // Nothing here is about the machine's configuration, and a build that
        // spelled this the way it spells absence would send its reader to
        // export a key that is already correct and was already presented.
        #expect(canaryIsAbsent)
        let endpoint = try StubEndpoint(
            stage, named: "refusing",
            replying: httpResponse(401, "Unauthorized", body: providerRefusal))
        try endpoint.start()
        defer { endpoint.stop() }
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        var environment = try stage.credentialStation(port: endpoint.port,
                                                      credential: "env:\(toldApartName)")
        environment[toldApartName] = toldApartValue

        let ending = try endpointEnding(task: toldApartTask, backend: "omlx/qwen",
                                        in: environment)

        // ANTI-VACUITY. The key really did resolve and really did travel, so
        // what follows is about a rejection rather than about a dispatch that
        // never happened.
        let presented = endpoint.request["Authorization"] ?? "no Authorization header at all"
        #expect(endpoint.request["Authorization"] == "Bearer \(toldApartValue)", """
        cowork presented `\(presented)`, so this dispatch was never rejected by the provider \
        and the assertions below are about something else entirely: \
        \(endpoint.request.summary)
        """)
        #expect(!ending.dispatchWasRefused, """
        the dispatch was REFUSED rather than admitted, although the credential was resolved \
        and presented: \(ending.status.prefix(400))
        """)
        #expect(ending.status.contains("state: failed"), """
        a 401 from the provider did not fail the dispatch: \(ending.status.prefix(600))
        """)
        #expect(ending.status.contains("diagnostic: endpoint.http=401"), """
        the status cowork actually saw is not in the record, so a reader cannot tell a \
        provider refusing a key from cowork never having one: \(ending.status.prefix(600))
        """)
        #expect(outcomesNamed(in: ending.status).isEmpty, """
        a key the provider REFUSED was reported in the credential vocabulary — \
        \(outcomesNamed(in: ending.status)). Those five words are about resolving a reference \
        on this machine, and this one resolved: \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains(absentWording), """
        a key the provider refused is described with the words of one nobody set: \
        \(ending.status.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a provider needing no credential is dispatched rather than refused`() throws {
        // The third outcome, and the arm that stops every absence above from
        // being satisfied by a build that refuses every endpoint dispatch there
        // is. A row naming no credential needs none — and presents none.
        #expect(canaryIsAbsent)
        let endpoint = try StubEndpoint(stage, named: "uncredited",
                                        replying: completionResponse(saying: "PVD-006 two"))
        try endpoint.start()
        defer { endpoint.stop() }
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        let environment = try stage.credentialStation(port: endpoint.port, credential: nil)

        let ending = try endpointEnding(task: toldApartTask, backend: "omlx/qwen",
                                        in: environment)

        #expect(!ending.dispatchWasRefused, """
        a provider row naming no credential was refused for want of one: \
        \(ending.status.prefix(400))
        """)
        #expect(ending.status.contains("state: succeeded"), "\(ending.status.prefix(600))")
        #expect(endpoint.request["Authorization"] == nil, """
        cowork presented an Authorization header for a row that names no credential: \
        \(endpoint.request.summary)
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.providers.a_missing_credential_is_told_apart_from_a_rejected_one
