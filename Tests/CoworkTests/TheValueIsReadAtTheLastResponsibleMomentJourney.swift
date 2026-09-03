//: @use-case:credential.source.the_value_is_read_at_the_last_responsible_moment
import Foundation
import Testing

/// The journey for
/// `credential.source.the_value_is_read_at_the_last_responsible_moment`.
///
/// Clause 15, which defers to ADR 006 clause 3: the file is read when a dispatch
/// needs a value, and is never held for the process lifetime. Clause 12 puts the
/// same fact the other way round — a file that did not exist at start-up and
/// appears later is governed exactly like any other, because authority lives at
/// resolution.
///
/// ```
///   NO FILE AT START-UP, a file by dispatch time   → it answers
///   A ROTATED VALUE BETWEEN TWO DISPATCHES         → the second dispatch
///                                                    carries the new one
/// ```
///
/// The rotation arm is the one a cache fails. A build that read `.env` once at
/// start-up, or held the parsed file for the process lifetime, passes every
/// other suite in this slice and fails here — and would go on authorising
/// against a key its user had already rotated away.
///
/// No stronger memory claim is made anywhere, and none is tested: parsing a file
/// holds what it parses, and clause 15 says so rather than promising otherwise.
@Suite
struct TheValueIsReadAtTheLastResponsibleMomentJourney {
    private let stage: JourneyStage
    private let endpoint: StubEndpoint

    /// The value the file holds for the SECOND dispatch.
    private static let rotated = "sk-red-ROTATED-VALUE-032e"

    init() throws {
        stage = try JourneyStage()
        endpoint = try StubEndpoint(stage, named: "moment",
                                    replying: completionResponse(
                                        saying: CredentialPayload.answer),
                                    servingUpTo: 2)
        try endpoint.start()
    }

    @Test func `a file that appears after start-up answers like any other`() throws {
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        let environment = try stage.credentialStation(port: endpoint.port)
        stage.removeCredentialFile()

        #expect(try handshakeAnswered(in: environment), """
        cowork refused to start on a station with no credential file. Absence is not a fault.
        """)

        var trouble: Error?
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in
                do { try self.stage.plantCredential() } catch { trouble = error }
                return .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": CredentialPayload.task,
                                                 "backend": "omlx/qwen",
                                                 "workspace": NSNull()])
            },
            { replies in .call(id: 3, "dispatch_wait", ["id": identifier(replies[2]),
                                               "timeout_seconds": 20]) },
        ], environment: environment)

        #expect(trouble == nil, "\(String(describing: trouble))")
        #expect(replies[2]?.isError == false, """
        a file that appeared while cowork was serving was not read at all, so the value is being \
        looked for at start-up rather than at the moment a dispatch needs it: \
        \(replies[2]?.text.prefix(400) ?? "no reply")
        """)
        #expect(endpoint.received.contains("Bearer \(CredentialPayload.fromFile)\r\n"),
                "\(endpoint.request.summary)")
        #expect(canaryIsAbsent)
    }

    @Test func `a value rotated between two dispatches is the value the second one carries`()
        throws {
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        let environment = try stage.credentialStation(port: endpoint.port)
        try stage.plantCredential()

        var trouble: Error?
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": CredentialPayload.task,
                                             "backend": "omlx/qwen", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait", ["id": identifier(replies[2]),
                                               "timeout_seconds": 20]) },
            { _ in
                // The user rotates the key, exactly as the design's protocol
                // asks: a complete fresh file, replaced rather than edited.
                do { try self.stage.plantCredential(Self.rotated) } catch { trouble = error }
                return .call(id: 4, "dispatch_start", ["intent": "a journey dispatch", "task": CredentialPayload.task,
                                                 "backend": "omlx/qwen", "workspace": NSNull()])
            },
            { replies in .call(id: 5, "dispatch_wait", ["id": identifier(replies[4]),
                                               "timeout_seconds": 20]) },
        ], environment: environment)

        #expect(trouble == nil, "\(String(describing: trouble))")
        #expect(replies[4]?.isError == false, """
        the second dispatch was refused: \(replies[4]?.text.prefix(400) ?? "no reply")
        """)
        #expect(endpoint.request.count == 2, """
        the endpoint saw \(endpoint.request.count) requests rather than two, so this journey \
        cannot say which value the second dispatch carried: \(endpoint.request.summary)
        """)
        #expect(endpoint.received.contains("Bearer \(CredentialPayload.fromFile)\r\n"), """
        the first dispatch did not carry the file's original value: \(endpoint.request.summary)
        """)
        #expect(endpoint.received.contains("Bearer \(Self.rotated)\r\n"), """
        THE ROTATED VALUE NEVER TRAVELLED. The file is read at the last responsible moment and \
        never held for the process lifetime — a build that cached it goes on authorising against \
        a key its user has already replaced: \(endpoint.request.summary)
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end credential.source.the_value_is_read_at_the_last_responsible_moment
