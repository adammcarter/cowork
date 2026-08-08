//: @use-case:credential.source.one_validator_owns_the_credential_name
import Foundation
import Testing

/// Names a configuration must not be able to hold, because the credential file
/// could never legally define them.
private let unreachableNames: [String] = [
    "1BAD", "A-B", "A B", "A.B", String(repeating: "A", count: 257),
]

/// Exactly the bound: 256 ASCII characters, inclusive.
private let longestLegalName = String(repeating: "A", count: 256)

/// The journey for `credential.source.one_validator_owns_the_credential_name`.
///
/// Clause 16's second half. The name limit is owned by `CredentialReference` and
/// used by BOTH the configuration reader and the file parser, so configuration
/// cannot accept an `env:NAME` the file could never legally define.
///
/// ```
///   A REFERENCE CONFIGURATION CANNOT SUPPLY is an unreachable reference by
///   construction. It loads, it serves, and the first dispatch that needs it
///   reports a credential that is "absent" from a file it could not have been
///   written into — a diagnosis that sends its reader to edit the wrong file.
/// ```
///
/// The rule itself is pinned by `OneValidatorOwnsTheCredentialNameTests`. What
/// is here is that the built executable applies it: refused before a tool is
/// served, and a name of exactly the bound still working end to end.
@Suite
struct OneValidatorOwnsTheCredentialNameJourney {
    private let stage: JourneyStage
    private let endpoint: StubEndpoint

    init() throws {
        stage = try JourneyStage()
        endpoint = try StubEndpoint(stage, named: "names",
                                    replying: completionResponse(
                                        saying: CredentialPayload.answer))
        try endpoint.start()
    }

    @Test(arguments: unreachableNames)
    func `a reference no file could define stops cowork serving`(name: String) throws {
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: endpoint.port,
                                                      credential: "env:\(name)")
        try stage.plantCredential()

        #expect(try handshakeAnswered(in: environment) == false, """
        cowork served a configuration referencing `env:\(name.prefix(40))`, which the credential \
        file's own grammar can never define. The reference is unreachable by construction and \
        the first dispatch needing it would report it as absent.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a name of exactly the bound resolves from the file`() throws {
        // The control, and the boundary from the usable side: 256 characters is
        // INCLUSIVE, and both readers have to agree about it or a legal
        // reference resolves to nothing.
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        let environment = try stage.credentialStation(port: endpoint.port,
                                                      credential: "env:\(longestLegalName)")
        try stage.plantCredentialFile("\(longestLegalName)=\(CredentialPayload.fromFile)\n")

        let answer = try credentialDispatch(in: environment)

        #expect(!answer.reply.isError, """
        a 256-character name was refused somewhere between the configuration reader and the \
        file parser: \(answer.reply.text.prefix(400))
        """)
        #expect(endpoint.request["Authorization"] == "Bearer \(CredentialPayload.fromFile)",
                "\(endpoint.request.summary)")
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end credential.source.one_validator_owns_the_credential_name
