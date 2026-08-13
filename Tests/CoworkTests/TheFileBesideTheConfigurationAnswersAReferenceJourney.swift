//: @use-case:credential.source.the_file_beside_the_configuration_answers_a_reference
import Foundation
import Testing

/// The journey for
/// `credential.source.the_file_beside_the_configuration_answers_a_reference`.
///
/// ADR 032 clauses 1 and 3. The whole slice rests on this one fact and nothing
/// else here means anything without it: when the process environment supplies no
/// value, a key sitting in `.env` beside the configuration is resolved anyway.
///
/// ```
///   THE GATE     an `env:` reference the launch environment never held
///                resolves from the file in the CONFIGURATION's own directory
///   THE PROOF    the stub endpoint's request carries the file's value in the
///                one header this dialect uses — and it is the value from the
///                configuration's OWN directory, not from a `.env` one level up
/// ```
///
/// The decoy is the half that makes the claim exact. "Beside the configuration"
/// and "at a fixed home-relative path" are the same thing for the default
/// install and different things everywhere else, so a station whose parent
/// directory also holds a `.env` is the only shape that can tell them apart.
@Suite
struct TheFileBesideTheConfigurationAnswersAReferenceJourney {
    private let stage: JourneyStage
    private let endpoint: StubEndpoint

    init() throws {
        stage = try JourneyStage()
        endpoint = try StubEndpoint(stage, named: "beside",
                                    replying: completionResponse(
                                        saying: CredentialPayload.answer))
        try endpoint.start()
    }

    @Test func `resolves a reference the launch environment never held`() throws {
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        let environment = try stage.credentialStation(port: endpoint.port)
        try stage.plantCredential()
        #expect(ProcessInfo.processInfo.environment[CredentialPayload.reference] == nil, """
        this machine exports \(CredentialPayload.reference), so the environment could have \
        answered and the file proves nothing.
        """)

        let answer = try credentialDispatch(in: environment)

        #expect(!answer.reply.isError, """
        a reference the file defines was refused, so the file answered nothing: \
        \(answer.reply.text.prefix(400))
        """)
        #expect(endpoint.request["Authorization"] == "Bearer \(CredentialPayload.fromFile)", """
        the request did not carry the file's value as `Authorization: Bearer <value>`. It went \
        as `\(endpoint.request["Authorization"] ?? "no Authorization header at all")`: \
        \(endpoint.request.summary)
        """)
        #expect(endpoint.received.contains(CredentialPayload.task), """
        the task never reached the endpoint at all, so nothing above is about the credential: \
        \(endpoint.request.summary)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `reads the file beside the configuration it was told to read`() throws {
        // A cowork told to read a different configuration reads THAT
        // configuration's credentials (clause 1). The decoy one level up is what
        // a fixed home-relative path would have found.
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        let decoy = "sk-red-WRONG-DIRECTORY-VALUE-032d"
        try stage.plantCredential(decoy)

        let inner = stage.root.appendingPathComponent("station")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try """
        [provider.omlx]
        base_url = "http://127.0.0.1:\(endpoint.port)"
        kind = "openai_compatible"
        credential = "env:\(CredentialPayload.reference)"
        """.write(to: inner.appendingPathComponent("config.toml"), atomically: true,
                  encoding: .utf8)
        guard FileManager.default.createFile(
            atPath: inner.appendingPathComponent(".env").path,
            contents: Data("\(CredentialPayload.reference)=\(CredentialPayload.fromFile)\n".utf8),
            attributes: [.posixPermissions: 0o600]) else {
            Issue.record("the inner station's .env could not be planted")
            return
        }

        let answer = try credentialDispatch(in: [
            "COWORK_CONFIG": inner.appendingPathComponent("config.toml").path,
            "COWORK_RECORDS": inner.appendingPathComponent("dispatches").path,
        ])

        #expect(!answer.reply.isError, "\(answer.reply.text.prefix(400))")
        #expect(endpoint.request["Authorization"] == "Bearer \(CredentialPayload.fromFile)", """
        the value that travelled did not come from the configuration's own directory: \
        \(endpoint.request.summary)
        """)
        #expect(!endpoint.received.contains(decoy), """
        the `.env` one directory ABOVE the configuration answered, so the file is being found \
        by a path of cowork's choosing rather than beside the configuration it was given: \
        \(endpoint.request.summary)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `only the file called dot env answers`() throws {
        // Clause 1 names ONE file. A sibling `env`, `.envrc` or `.env.local` is
        // somebody else's convention — direnv's, a shell's, a bundler's — and
        // reading any of them would widen the trust boundary to files this
        // design never inspected, silently, on machines that already have them.
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: endpoint.port)
        stage.removeCredentialFile()
        let decoy = "sk-red-WRONG-FILENAME-VALUE-032h"
        for name in ["env", ".envrc", ".env.local", ".env.bak"] {
            guard FileManager.default.createFile(
                atPath: stage.root.appendingPathComponent(name).path,
                contents: Data("\(CredentialPayload.reference)=\(decoy)\n".utf8),
                attributes: [.posixPermissions: 0o600]) else {
                Issue.record("the `\(name)` decoy could not be planted")
                return
            }
        }

        let answer = try credentialDispatch(in: environment)

        #expect(outcomesNamed(in: answer.reply.text) == [CredentialSource.absent], """
        four decoys sit beside the configuration and `.env` itself does not exist, so the only \
        correct answer is `absent`. Cowork said \(outcomesNamed(in: answer.reply.text)): \
        \(answer.reply.text.prefix(400))
        """)
        #expect(!endpoint.received.contains(decoy), """
        A FILE THAT IS NOT `.env` SUPPLIED A CREDENTIAL. `env`, `.envrc` and `.env.local` belong \
        to other tools, and reading them widens the trust boundary to files this design never \
        inspected: \(endpoint.request.summary)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a station with no file at all serves and calls the reference absent`() throws {
        // The control for every fault row below: no file is ABSENT, absence is
        // not a fault, and cowork goes on serving. A build that refused to start
        // here would refuse every default installation on earth.
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: endpoint.port)
        stage.removeCredentialFile()

        #expect(try handshakeAnswered(in: environment), """
        cowork refused to serve a station whose `.env` simply does not exist. Absence is not a \
        source fault, and preflight grants and refuses nothing on it.
        """)

        let answer = try credentialDispatch(in: environment)

        #expect(answer.reply.isError, "\(answer.reply.text.prefix(400))")
        #expect(outcomesNamed(in: answer.reply.text) == [CredentialSource.absent], """
        a reference nothing defines came back as \(outcomesNamed(in: answer.reply.text)) rather \
        than exactly `\(CredentialSource.absent)`: \(answer.reply.text.prefix(400))
        """)
        #expect(answer.reply.text.contains(CredentialPayload.reference), """
        the refusal does not name the variable, so a caller is told the dispatch failed and \
        nothing about which fix to apply: \(answer.reply.text.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end credential.source.the_file_beside_the_configuration_answers_a_reference
