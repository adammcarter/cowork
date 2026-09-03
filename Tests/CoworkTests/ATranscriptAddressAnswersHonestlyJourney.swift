//: @use-case:dispatch.resources.an_address_answers_honestly_or_not_at_all
import Foundation
import Testing

/// The journey for `dispatch.resources.an_address_answers_honestly_or_not_at_all`.
///
/// Four questions that look like one, and a build that collapses any pair of
/// them tells a caller something untrue:
///
/// ```
///   not an address cowork mints    ─► REFUSED  -32602   nothing was looked up
///   a dispatch nobody wrote down   ─► REFUSED  -32002   the address names nothing
///   a generation that was reclaimed─► ANSWERED  state: purged, and NO payload
///   a channel the worker never used─► ANSWERED  state: available, zero bytes
/// ```
///
/// The last two are the pair that matters. "The bytes were there and were taken
/// away" and "the worker said nothing on this channel" are read by a caller as
/// *there was more and looking is pointless* and *there was never anything* —
/// and a build that answered both with an empty payload would make the first
/// indistinguishable from the second. That is the same collapse
/// `dispatch_output` refuses when it answers `purged / generation_deleted`
/// rather than ending a traversal.
///
/// And the first two are a pair too: a refusal that looked something up and one
/// that did not are different facts about what cowork touched. An identifier is
/// MINTED by cowork and never supplied, so a string that could not be one is not
/// an address — refused before any path is built out of it.
@Suite(.serialized)
struct ATranscriptAddressAnswersHonestlyJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    private func station(_ name: String, worker: String,
                         ceiling: Int = 67_108_864) throws -> [String: String] {
        try stage.configured(
            stage.backend(name, running: try stage.script(name, worker))
                + sealedCeiling(ceiling))
    }

    @Test(arguments: [
        // The scheme is cowork's own; another scheme is another server's
        // business and never a file on this disk.
        "file:///etc/passwd",
        "cowork://dispatch/d_00000000-0000-4000-8000-000000000000",
        "cowork://dispatch/d_00000000-0000-4000-8000-000000000000/stdlog",
        "cowork://dispatch/d_00000000-0000-4000-8000-000000000000/stdout/extra",
        // Traversal, in the one field a caller controls. Cowork mints every
        // identifier, so this is not one — and nothing is opened to find out.
        "cowork://dispatch/../../../../etc/passwd/stdout",
        "cowork://dispatch//stdout",
        "cowork://worker/d_00000000-0000-4000-8000-000000000000/stdout",
    ])
    func `a string that is not an address cowork mints is refused before anything is opened`(
        uri: String
    ) throws {
        let environment = try station("refusing", worker: "printf 'anything\\n'")
        let read = try readResource(from: environment, uri: uri)

        let error = try #require(read.error, """
        `\(uri)` was answered rather than refused: \(read.summary)
        """)
        #expect(error["code"] as? Int == -32602, """
        `\(uri)` was refused, but not as a malformed request — a caller cannot tell "that is \
        not an address" from "there is no such transcript": \(error)
        """)
        #expect(read.contentCount == 0, "a refusal carried contents: \(read.summary)")
    }

    @Test func `an address for a dispatch nobody wrote down names nothing`() throws {
        let environment = try station("absent", worker: "printf 'anything\\n'")
        // Well-formed and never minted: the shape is right, so this reaches the
        // store and the store is what says no.
        let never = "d_\(UUID().uuidString)"
        let read = try readResource(from: environment, uri: transcriptAddress(never, "stdout"))

        let error = try #require(read.error, """
        an address for a dispatch that never existed was answered: \(read.summary)
        """)
        #expect(error["code"] as? Int == -32002, """
        the spec's resource-not-found code is what a client branches on to tell a missing \
        resource from a bad request: \(error)
        """)
        let message = (error["message"] as? String) ?? ""
        #expect(message.contains(never), """
        the refusal does not name the dispatch it could not find: \(error)
        """)
    }

    @Test func `an address whose generation was reclaimed reports the loss`() throws {
        // A ceiling small enough that a second pair of runs reclaims the first.
        let environment = try station("reclaimed", worker: noisyWorker(lines: 1200),
                                      ceiling: 262_144)
        let early = try ranInOrder(2, to: "reclaimed", in: environment,
                                   labelled: "the early runs")
        let oldest = early[0]
        let address = transcriptAddress(oldest, "stdout")

        // THE CONTROL. Every assertion below is about an address that comes back
        // `purged`; without reading it while the generation is still there, a
        // build that answered `purged` for EVERYTHING would satisfy the row.
        let before = try readResource(from: environment, uri: address)
        #expect(before.state == "available", """
        the address did not serve this transcript even before the reclaim, so the `purged` \
        below is not evidence of a purge: \(before.summary)
        """)
        #expect(before.payload?.isEmpty == false, "\(before.summary)")

        _ = try ranInOrder(2, to: "reclaimed", in: environment,
                           labelled: "the runs that overflow")
        #expect(!hasGenerationOnDisk(oldest, under: records), """
        the generation the ceiling should have reclaimed is still on the disk:
        \(sealedBytesBreakdown(under: records))
        """)

        let after = try readResource(from: environment, uri: address)
        #expect(after.error == nil, """
        a reclaimed transcript is not a missing address — the dispatch is still on the disk \
        and what it was survives for ever; only the bytes are gone: \(after.summary)
        """)
        #expect(after.state == "purged", """
        an address was served out of a generation the ceiling took away, or answered with \
        something other than the loss: \(after.summary)
        """)
        #expect(after.reason == "generation_deleted", """
        an administrative loss, in those words — the same words `dispatch_output` uses: \
        \(after.summary)
        """)
        #expect(after.contentCount == 1, """
        a payload content item came back for bytes that are gone. An empty payload beside \
        `state: purged` invites a reader to treat the emptiness as the answer: \(after.summary)
        """)
        #expect(after.payload == nil, "\(after.summary)")

        // AND IT IS STILL LISTED — the half of the listing decision that only a
        // test can hold, because it is the counter-intuitive half.
        //
        // Nothing rewrites a record when its generation is reclaimed, and the
        // listing reads records rather than opening a generation per candidate.
        // So LISTED means "the record says it sealed" and READABLE means "the
        // file is still there", and the gap between them is real. Closing it
        // would cost an open per dispatch per listing call and buy an answer
        // that is stale before a client can use it — the ceiling can take a
        // generation between the listing and the read.
        let listed = try listResources(from: environment)
        #expect(listed.uris.contains(address), """
        a purged transcript vanished from the listing. That is a claim the listing cannot \
        make without opening every generation it names, and this build does not: \
        \(listed.summary)
        """)
    }

    @Test func `a channel the worker never used is an honest empty transcript`() throws {
        let environment = try station("quiet", worker: "printf 'ONLY-ON-STDOUT\\n'")
        let id = try #require(try ranInOrder(1, to: "quiet", in: environment).first)

        let read = try readResource(from: environment, uri: transcriptAddress(id, "stderr"))

        #expect(read.error == nil, """
        a channel the worker never wrote to is not a missing address: \(read.summary)
        """)
        #expect(read.state == "available", """
        an empty channel is available and empty, not unavailable — cowork watched it and it \
        said nothing, which is an observation: \(read.summary)
        """)
        #expect(read.bytesRetained == 0, "\(read.summary)")
        #expect(read.bytesServed == 0, "\(read.summary)")
        #expect(read.whole == "true", """
        an empty channel arrived whole and must say so, or a caller goes looking for a head \
        that does not exist: \(read.summary)
        """)
        #expect(read.contentCount == 2, """
        an empty channel HAS a payload — an empty one — and that is what tells it apart from \
        a purge, which has none: \(read.summary)
        """)
        #expect(read.payload == Data(), "\(read.summary)")
        #expect(read.next == nil, "\(read.summary)")
    }

    @Test func `an address for a dispatch that has not sealed yet is not ready`() throws {
        // A worker that is still going. The address exists — the dispatch does —
        // and there is nothing sealed behind it yet, which is a third answer
        // again: not missing, not purged, not empty.
        //
        // ONE SESSION throughout, so the process answering about the dispatch is
        // the process that owns it. Asking a second cowork about a worker the
        // first is still running would be asking about work whose owner had just
        // been taken away.
        let environment = try station("running", worker: "sleep 20\n")
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch",
                          "task": "RESOURCES: a worker that has not finished",
                          "backend": "running", "workspace": NSNull()]) },
            { replies in .request(id: 3, method: "resources/read",
                                  params: ["uri": transcriptAddress(minted(replies, at: 2),
                                                                    "stdout")]) },
            { replies in .call(id: 4, "dispatch_cancel", ["id": minted(replies, at: 2)]) },
        ], environment: environment)
        let read = ResourceRead(replies[3])

        #expect(read.error == nil, """
        a live dispatch's address is a real address — it is the bytes that are not there \
        yet: \(read.summary)
        """)
        #expect(read.state == "not_ready", """
        a running worker's transcript was published, or answered as something other than \
        not-yet: \(read.summary)
        """)
        #expect(read.contentCount == 1, "\(read.summary)")
    }
}
//: @use-case:end dispatch.resources.an_address_answers_honestly_or_not_at_all
