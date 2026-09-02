import Foundation
import Testing

/// A host that does not resolve, a host that refuses, and a connection lost
/// halfway through the body are three different fixes, and a catalogue that
/// called all of them `transport_fault` and stopped there would leave a caller
/// with nothing to act on.
///
/// ```
///   the name does not resolve   check the base URL, or the DNS
///   the port refuses            the server is not running
///   the body stops halfway      it IS running, and something cut the answer
/// ```
///
/// The claim is DISTINCTNESS, so it is one test rather than three: three
/// separate arms each asserting "the fault says transport" all pass on a build
/// that answers the same word to everything, and there is no assertion anywhere
/// that could notice.
///
/// **The fourth, a host that accepts and then says nothing, is not here.** It
/// needs a bound `catalogue` does not have, and there is no standing ceiling to
/// borrow: a dispatch is bounded only where its row declares `timeout_seconds`,
/// and a provider row cannot. So a journey staging a hang would hold the suite
/// until something else stopped it. The design names `timeout` in the fault
/// vocabulary without naming the bound that produces it, and that gap is
/// reported rather than papered over with a test that cannot run.
@Suite
struct FourWaysToNotReachAHostAreFourFaultsJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A host on a TLD reserved by RFC 2606 for exactly this. Never a real name:
    /// a fixture that resolved to somebody's server would be measuring them.
    private static let unresolvable = "http://catalogue-no-such-host-9f31.invalid:9"

    /// A 200 that promises four kilobytes and delivers a fragment, then closes.
    /// The endpoint IS there and IS answering — which is what makes this a
    /// different fault from a refused connection rather than a louder version
    /// of one.
    private func bodyCutInHalf(named name: String) -> String {
        let log = stage.path("\(name)-request.log")
        return """
        { trap 'exit 0' TERM INT
          n=0
          until [ -s "\(log)" ] || [ $n -ge 600 ]; do sleep 0.1; n=$((n+1)); done
          printf 'HTTP/1.1 200 OK\\r\\nContent-Type: application/json\\r\\n'
          printf 'Content-Length: 4096\\r\\n\\r\\n'
          printf '{"object":"list","data":[{"id":"CATALOGUE-CUT-'; }
        """
    }

    /// One catalogue call against one provider, and the row it produced.
    private func fault(from providers: String) throws -> (row: CatalogueRow?, raw: String) {
        let answer = try catalogueAnswer(from: try stage.catalogueConfigured(providers))
        return (answer.row("served"), answer.raw)
    }

    @Test func `tells a name that does not resolve from a port that refuses from a body that stops`()
        throws
    {
        #expect(canaryIsAbsent)

        // A port nothing holds: reserved by a stub and released before the call,
        // so it is a port on THIS machine that answers RST rather than a number
        // somebody guessed.
        let vacated = try StubEndpoint(stage, named: "vacated",
                                       replying: modelsResponse(rawIDs: ["red/one"]))
        try vacated.start()
        let refusedPort = vacated.port
        vacated.stop()

        let cut = try StubEndpoint(stage, named: "cut", producing: bodyCutInHalf(named: "cut"))
        try cut.start()
        defer { cut.stop() }

        let unresolved = try fault(from: stage.providerRow("served",
                                                           baseURL: Self.unresolvable))
        let refused = try fault(from: stage.providerRow("served", port: refusedPort))
        let interrupted = try fault(from: stage.providerRow("served", port: cut.port))

        let rows = [("a name that does not resolve", unresolved),
                    ("a port that refuses", refused),
                    ("a body that stops halfway", interrupted)]
        for (what, answered) in rows {
            let row = try #require(answered.row, "\(what): \(answered.raw.prefix(600))")
            #expect(row.listing == "unavailable", "\(what): \(row.raw)")
            let fault = try #require(row.fault, "\(what): \(row.raw)")
            #expect(CatalogueFault.every.contains(where: { fault.contains($0) }), """
            \(what) produced `\(fault)`, which is not a word in cowork's own vocabulary — so a \
            caller is reading whatever the transport happened to say: \(row.raw)
            """)
        }

        let faults = rows.map { $0.1.row?.fault ?? "nothing" }
        #expect(Set(faults).count == 3, """
        three different failures produced \(Set(faults).count) different fault(s): \(faults). \
        A caller cannot tell "fix the URL" from "start the server" from "the answer was cut", \
        and every one of those is a different thing to do next.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `never lets a cut listing become a catalogue of what arrived`() throws {
        // The fragment is valid JSON's opening and nothing more. A build that
        // decoded what it held would produce a catalogue from an answer nobody
        // finished sending.
        #expect(canaryIsAbsent)
        let cut = try StubEndpoint(stage, named: "half", producing: bodyCutInHalf(named: "half"))
        try cut.start()
        defer { cut.stop() }

        let answered = try fault(from: stage.providerRow("served", port: cut.port))

        let row = try #require(answered.row, "\(answered.raw.prefix(600))")
        #expect(row.listing != "catalogue", """
        a body that stopped halfway was reported as a listing that arrived: \(row.raw)
        """)
        #expect(row.modelIDs.isEmpty, "\(row.raw)")
        #expect(!answered.raw.contains("CATALOGUE-CUT-"), """
        the fragment the endpoint managed to send was rendered as a model id: \
        \(answered.raw.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }
}
