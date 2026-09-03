//: @use-case:dispatch.resources.a_transcript_is_readable_by_its_address
import Foundation
import Testing

/// The journey for `dispatch.resources.a_transcript_is_readable_by_its_address`.
///
/// A dispatch's transcript is exactly what an MCP RESOURCE is for: a thing with
/// an address a client can read and re-read, without spending a tool call and
/// walking a cursor to find out what a worker said.
///
/// ```
///   dispatch_output                     resources/read
///   ───────────────                     ──────────────
///   a tool call, an argument            an address
///   base64, always                      text when it is text, bytes when it is not
///   a cursor to walk                    the tail, bounded, and it SAYS so
///
///                    ONE SLICING RULE UNDERNEATH
///                    ───────────────────────────
///        the bytes must be the same bytes, out of the same generation
/// ```
///
/// **That agreement is the load-bearing claim of this whole surface, and it is
/// why the two doors share one slicer rather than two implementations of the
/// same arithmetic.** Two doors onto one transcript that disagreed about what a
/// worker said would be worse than one door: a caller comparing them has nothing
/// to tell design from defect, which is the exact failure `served: transcript`
/// was added to `dispatch_output` for.
///
/// Both arms matter and only the second one is hard. Under the bound the whole
/// channel fits and any build that reads the file at all passes; PAST it the
/// slice is a tail of a chosen size taken at exact byte offsets, and that is
/// where two implementations drift.
@Suite(.serialized)
struct AWorkerTranscriptIsReadableByAddressJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A station whose worker says `lines` × 64 bytes on stdout, with a ceiling
    /// far above anything it can produce — this row is about the READ, and a
    /// generation reclaimed underneath it would be a different row's subject.
    private func station(_ name: String, lines: Int) throws -> [String: String] {
        try stage.configured(
            stage.backend(name, running: try stage.script(name, noisyWorker(lines: lines)))
                + sealedCeiling(67_108_864))
    }

    @Test func `the whole of a small transcript arrives at its address`() throws {
        let environment = try station("small", lines: 100)
        let id = try #require(try ranInOrder(1, to: "small", in: environment).first)
        let address = transcriptAddress(id, "stdout")

        let read = try readResource(from: environment, uri: address)
        let page = try outputPage(from: environment, id: id, source: "stdout")

        #expect(read.error == nil, "the address was refused: \(read.summary)")
        #expect(read.state == "available", "\(read.summary)")
        #expect(page.state == "available", """
        `dispatch_output` did not serve this dispatch either, so the agreement below would \
        be two doors agreeing about nothing: \(page.summary)
        """)
        #expect(read.generation == page.generation, """
        the two doors served different generations — \(read.generation ?? "<none>") against \
        \(page.generation ?? "<none>"): \(read.summary)
        """)
        let served = try #require(read.payload, "no payload came back: \(read.summary)")
        #expect(served == page.bytes, """
        the address and `dispatch_output` disagree about what the worker said: the address \
        served \(served.count) bytes and the tool served \(page.bytes?.count ?? 0).
        """)
        #expect(served.count > 0, """
        an empty payload agrees with an empty page, and both would be vacuous: \(read.summary)
        """)
        #expect(read.whole == "true", """
        a channel that fits inside the bound was reported as partial: \(read.summary)
        """)
        #expect(read.bytesWithheld == 0, "\(read.summary)")
        #expect(read.next == nil, """
        a `next:` call was offered for a transcript that arrived whole: \(read.summary)
        """)
        // The worker's own words, so a build that served a plausible-looking
        // empty answer cannot pass the byte comparison by agreeing with itself.
        #expect(String(decoding: served, as: UTF8.self).contains("PURGE JOURNEY:"), """
        the payload does not carry what the worker actually printed: \(read.summary)
        """)
    }

    @Test func `a transcript past the bound is served as its tail, and says so`() throws {
        let environment = try station("noisy", lines: 1600)
        let id = try #require(try ranInOrder(1, to: "noisy", in: environment).first)
        let address = transcriptAddress(id, "stdout")

        let read = try readResource(from: environment, uri: address)
        // NO `max_bytes`, deliberately: the standing page is the bound a caller
        // who named none gets, and it is the bound an address gets for the same
        // reason — neither caller asked cowork to put a megabyte in one message.
        let page = try outputPage(from: environment, id: id, source: "stdout")

        #expect(read.state == "available", "\(read.summary)")
        let served = try #require(read.payload, "\(read.summary)")
        #expect(served == page.bytes, """
        past the bound the two doors sliced differently: the address served \(served.count) \
        bytes and `dispatch_output` served \(page.bytes?.count ?? 0). This is the arm the \
        shared slicer exists for.
        """)
        #expect(read.generation == page.generation, "\(read.summary)")

        let retained = try #require(read.bytesRetained, "\(read.summary)")
        let servedCount = try #require(read.bytesServed, "\(read.summary)")
        #expect(retained > servedCount, """
        this worker did not overrun the bound, so the truncation half of this row is \
        vacuous — retained \(retained), served \(servedCount): \(read.summary)
        """)
        #expect(servedCount == served.count, """
        the header claims \(servedCount) bytes and \(served.count) arrived: \(read.summary)
        """)
        #expect(read.whole == "false", """
        a truncated transcript was reported as whole, which is the silent truncation this \
        surface exists to refuse: \(read.summary)
        """)
        #expect(read.bytesWithheld == retained - servedCount, """
        the withheld count does not account for the difference: \(read.summary)
        """)
        #expect(read["served-from"] == "tail", """
        a bounded read must say WHICH end it kept — the end of a worker's answer is where \
        the failure is: \(read.summary)
        """)
        let next = try #require(read.next, """
        a truncated read offered no way to reach the rest, so a caller is told there is more \
        and not how to get it: \(read.summary)
        """)
        #expect(next.contains("dispatch_output"), """
        the continuation names something other than the paging door: \(next)
        """)
        #expect(next.contains("\"cursor\""), """
        the continuation carries no cursor, so it resumes at the tail for ever: \(next)
        """)
    }

    @Test func `the address for the other channel is a different address`() throws {
        let environment = try stage.configured(
            stage.backend("both", running: try stage.script("both", """
                printf 'ON-STDOUT-ONLY\\n'
                printf 'ON-STDERR-ONLY\\n' >&2
                """))
                + sealedCeiling(67_108_864))
        let id = try #require(try ranInOrder(1, to: "both", in: environment).first)

        let out = try readResource(from: environment, uri: transcriptAddress(id, "stdout"))
        let err = try readResource(from: environment, uri: transcriptAddress(id, "stderr"))

        #expect(out.source == "stdout", "\(out.summary)")
        #expect(err.source == "stderr", "\(err.summary)")
        let spokenOut = String(decoding: out.payload ?? Data(), as: UTF8.self)
        let spokenErr = String(decoding: err.payload ?? Data(), as: UTF8.self)
        #expect(spokenOut.contains("ON-STDOUT-ONLY"), "\(out.summary)")
        #expect(spokenErr.contains("ON-STDERR-ONLY"), "\(err.summary)")
        #expect(!spokenOut.contains("ON-STDERR-ONLY"), """
        the two channels were flattened into one invented transcript, which is the \
        interleaving cowork never observed: \(out.summary)
        """)
        #expect(!spokenErr.contains("ON-STDOUT-ONLY"), "\(err.summary)")
    }

    @Test func `the handshake declares resources, and declares no firehose`() throws {
        let environment = try station("declared", lines: 10)
        let declared = try #require(try declaredResourceCapability(from: environment), """
        the server advertises no `resources` capability, so a client following the \
        handshake never asks for one.
        """)
        // Both DECIDED and both false. A live worker's transcript is not
        // readable at all until it seals, and a sealed one never changes again —
        // so there is nothing a subscription could report, and `listChanged`
        // would fire once per worker ending on a machine running six at a time,
        // buying a client a re-listing it did not ask for.
        #expect(declared["subscribe"] as? Bool == false, """
        a subscription was advertised over immutable sealed bytes: \(declared)
        """)
        #expect(declared["listChanged"] as? Bool == false, """
        a list-changed notification was advertised: one fires per seal and per reclaim, \
        which is a notification per worker ending: \(declared)
        """)
    }
}
//: @use-case:end dispatch.resources.a_transcript_is_readable_by_its_address
