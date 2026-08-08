//: @use-case:credential.source.the_reader_enforces_the_ceiling
import Foundation
import Testing

/// The journey for `credential.source.the_reader_enforces_the_ceiling`.
///
/// Clause 16. The number is 65,536 raw bytes INCLUSIVE — `Standing.ceilingBytes`
/// already, so it is one number to remember rather than two — and the boundary
/// is pinned from both sides, because a ceiling proved only by a file far too
/// large is a ceiling proved to be somewhere rather than to be here.
///
/// ```
///   65_536 bytes   ACCEPTED, and the value in it resolves
///   65_537 bytes   OVERSIZED
///   RAW bytes      a BOM, a CR and a newline all count, because they are
///                  what consumes the I/O
/// ```
///
/// Enforced by the READER — read at most ceiling + 1 and fail the moment that
/// byte exists. An `fstat` size is an early read-avoidance check and never an
/// early outcome: an inode can grow after it is measured, and a large size must
/// not win the answer before every trust check has passed. That second half is
/// proved next door, by the arm of
/// `TrustDominatesAndTheOutcomesAreOrderedJourney` where an oversized file with
/// a hostile mode answers `untrusted`.
@Suite
struct TheReaderEnforcesTheCeilingJourney {
    private let stage: JourneyStage
    private let endpoint: StubEndpoint

    init() throws {
        stage = try JourneyStage()
        endpoint = try StubEndpoint(stage, named: "ceiling",
                                    replying: completionResponse(
                                        saying: CredentialPayload.answer))
        try endpoint.start()
    }

    @Test func `accepts a file of exactly the ceiling`() throws {
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        let environment = try stage.credentialStation(port: endpoint.port)
        let bytes = Data.credentialFile(ofExactly: CredentialSource.ceilingBytes)
        #expect(bytes.count == CredentialSource.ceilingBytes, """
        the fixture is \(bytes.count) bytes, so this arm proves the ceiling is somewhere rather \
        than where.
        """)
        try stage.plantCredentialBytes(bytes)

        let answer = try credentialDispatch(in: environment)

        #expect(!answer.reply.isError, """
        a file of exactly \(CredentialSource.ceilingBytes) bytes was refused. The ceiling is \
        INCLUSIVE: \(answer.reply.text.prefix(400))
        """)
        #expect(endpoint.request["Authorization"] == "Bearer \(CredentialPayload.fromFile)",
                "\(endpoint.request.summary)")
        #expect(canaryIsAbsent)
    }

    @Test func `refuses one byte past the ceiling`() throws {
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: endpoint.port)
        stage.removeCredentialFile()
        let bytes = Data.credentialFile(ofExactly: CredentialSource.ceilingBytes + 1)
        #expect(bytes.count == CredentialSource.ceilingBytes + 1, "\(bytes.count) bytes staged")

        let answer = try credentialDispatchAfterPlanting({
            try self.stage.plantCredentialBytes(bytes)
        }, in: environment)

        #expect(answer.planting == nil, "\(String(describing: answer.planting))")
        #expect(outcomesNamed(in: answer.reply.text) == [CredentialSource.oversized], """
        a file one byte over the ceiling answered \(outcomesNamed(in: answer.reply.text)): \
        \(answer.reply.text.prefix(400))
        """)
        #expect(endpoint.received.isEmpty, """
        the task travelled on a credential read out of a file past the ceiling: \
        \(endpoint.received.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `the bytes that consume the io are the bytes that count`() throws {
        // A payload of exactly the ceiling, with a BOM in front of it. The
        // assignment is unchanged and perfectly valid; the file is three bytes
        // longer, and three bytes is what a reader has to read.
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: endpoint.port)
        stage.removeCredentialFile()
        var bytes = Data([0xEF, 0xBB, 0xBF])
        bytes.append(Data.credentialFile(ofExactly: CredentialSource.ceilingBytes))
        #expect(bytes.count == CredentialSource.ceilingBytes + 3, "\(bytes.count) bytes staged")

        let answer = try credentialDispatchAfterPlanting({
            try self.stage.plantCredentialBytes(bytes)
        }, in: environment)

        #expect(answer.planting == nil, "\(String(describing: answer.planting))")
        #expect(outcomesNamed(in: answer.reply.text) == [CredentialSource.oversized], """
        a byte-order mark did not count towards the ceiling, so the bound is on some notion of \
        content rather than on the bytes the reader actually consumes: \
        \(answer.reply.text.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end credential.source.the_reader_enforces_the_ceiling
