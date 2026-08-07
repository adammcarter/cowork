//: @use-case:capabilities.an_endpoint_row_is_a_name_and_never_a_contact
import Foundation
import Testing

/// The journey for `capabilities.an_endpoint_row_is_a_name_and_never_a_contact`.
///
/// A provider row has no executable to stat, so there is nothing for a
/// filesystem look to say about it — and cowork does not contact it, because a
/// look that opened sockets would be a tool that reaches out to a host on a
/// caller's behalf without being asked. The row states both absences by name:
///
/// ```
///   launch-preflight: not_applicable     there is no process image
///   reachability:     not_checked        stated, never implied — listing an
///                                        endpoint says nothing about whether
///                                        anything is listening
/// ```
///
/// And the URL is REDACTED to scheme, host and port. `base_url` is a free
/// string somebody wrote in a file: the credential field cannot leak a secret
/// (the reader already refuses a literal one) but `https://user:token@host/`
/// would, and so would a path or a query carrying an API key. A row reports the
/// three parts a caller needs to recognise the endpoint and not one part more.
@Suite
struct AnEndpointRowIsNotContactedJourney {
    private let stage: JourneyStage

    /// Every part that must never appear on the wire, planted in one URL.
    private let secret = "t0ps3cret"

    init() throws {
        stage = try JourneyStage()
    }

    private func configured() throws -> [String: String] {
        try stage.configured("""
        [cli.present]
        executable = "/bin/sh"
        args = ["-c", "true", "{task}"]
        task_delivery = "argv"

        [provider.omlx]
        base_url = "https://someone:\(secret)@127.0.0.1:8062/v1/private?key=\(secret)#frag"
        credential = "env:OMLX_TOKEN"

        [provider.plain]
        base_url = "https://api.example.com"
        """)
    }

    @Test func `says an endpoint was not contacted, rather than leaving it to be assumed`()
        throws
    {
        let answer = try capabilityAnswer(from: try configured())

        let row = try #require(answer.row("omlx"), "\(answer.raw)")
        #expect(row["transport"] == "endpoint")
        #expect(row["configuration-admission"] == "accepted")
        #expect(row["launch-preflight"] == "not_applicable",
                "there is no process image, so a filesystem word would be about nothing")
        #expect(row["reachability"] == "not_checked")
        #expect(row["launch-path-display"] == nil, "an endpoint has no executable to report")
    }

    @Test func `reports the endpoint as scheme, host and port and nothing else`() throws {
        let answer = try capabilityAnswer(from: try configured())

        let row = try #require(answer.row("omlx"), "\(answer.raw)")
        #expect(row.display("endpoint") == "https://127.0.0.1:8062",
                "the three parts that identify an endpoint, and not one part more")
    }

    @Test(arguments: ["t0ps3cret", "someone:", "/v1/private", "key=", "frag",
                      "OMLX_TOKEN"])
    func `never puts a credential, a path or a query on the wire`(fragment: String) throws {
        // Diagnostics are a sink a secret may not enter (ADR 006 clause 4), and
        // the credential REFERENCE is not for a caller to read either — it
        // names where a secret lives.
        let answer = try capabilityAnswer(from: try configured())

        #expect(answer.rows.count == 3, "no rows came back, so this proved nothing: \(answer.raw)")
        #expect(!answer.raw.contains(fragment),
                "`\(fragment)` reached the caller: \(answer.raw)")
    }

    @Test func `keeps a default port implicit rather than inventing one`() throws {
        // A URL that named no port must not acquire one: 443 would be cowork
        // stating something the configuration did not.
        let answer = try capabilityAnswer(from: try configured())

        let row = try #require(answer.row("plain"), "\(answer.raw)")
        #expect(row.display("endpoint") == "https://api.example.com")
    }

    @Test func `never lets a CLI row wear the endpoint vocabulary`() throws {
        let answer = try capabilityAnswer(from: try configured())

        let row = try #require(answer.row("present"), "\(answer.raw)")
        #expect(row["reachability"] == "not_applicable",
                "`not_checked` on a CLI row would claim a contact was even possible")
        #expect(row["endpoint-display"] == nil)
    }
}
//: @use-case:end capabilities.an_endpoint_row_is_a_name_and_never_a_contact
