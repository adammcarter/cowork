//: @use-case:dispatch.resources.a_transcript_resource_serves_bytes_not_prose
import Foundation
import Testing

/// The journey for `dispatch.resources.a_transcript_resource_serves_bytes_not_prose`.
///
/// A worker's output is UNTRUSTED BYTES, and the two rules that already govern
/// how those bytes reach a caller apply here whole:
///
/// ```
///   ADR 020 c9   invalid UTF-8 is not quietly replaced. the SDK's resource
///                contents distinguish text from binary, so the answer is to
///                USE that — text when it is text, a blob when it is not —
///                rather than to lossily convert and say nothing.
///
///   ADR 006 c7   a credential cowork itself resolved is replaced before the
///                bytes are sealed, and a second door onto the same sealed
///                bytes cannot be a way around it.
/// ```
///
/// The redaction arm asserts the ABSENCE of the planted value and never merely
/// the presence of a marker: a build that wrote `[redacted sk-red-CLI…]` would
/// satisfy a marker check perfectly and disclose the head of the value, which is
/// the last sentence of clause 7.
///
/// And the anti-vacuity guard runs beside every absence, because "the secret is
/// absent" is satisfied by a build that served nothing at all.
@Suite(.serialized)
struct ATranscriptResourceServesBytesNotProseJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `every byte value survives as bytes rather than being mangled`() throws {
        let environment = try stage.configured(
            stage.backend("bytes", running: try stage.script("bytes", everyByteValueWorker))
                + sealedCeiling(67_108_864))
        let id = try #require(try ranInOrder(1, to: "bytes", in: environment).first)

        let read = try readResource(from: environment, uri: transcriptAddress(id, "stdout"))

        #expect(read.state == "available", "\(read.summary)")
        #expect(read.contentEncoding == "base64", """
        bytes that are not valid text were carried as text. A lossy decode here replaces \
        every one of them with U+FFFD irreversibly, which is what ADR 020 clause 9 \
        forbids: \(read.summary)
        """)
        #expect(read.payloadText == nil, """
        the payload rode as a JSON string, so whatever survived is not what the worker \
        wrote: \(read.summary)
        """)
        let served = try #require(read.payloadBlob, """
        no binary payload came back for a channel of raw bytes: \(read.summary)
        """)
        #expect(served == everyByteValue, """
        \(served.count) bytes came back where 256 were written, or the values differ. \
        A NUL, a lone continuation byte and an unpaired surrogate are all ordinary here.
        """)
        #expect(read.payloadMimeType == "application/octet-stream", """
        bytes that are not text were labelled as something a client will try to decode: \
        \(read.summary)
        """)
    }

    @Test func `text that is text arrives as text, and not as base64`() throws {
        // The other half of the same decision, and without it the rule above is
        // satisfied by a build that base64s everything — which is what
        // `dispatch_output` does, and the reason it has to.
        let environment = try stage.configured(
            stage.backend("prose", running: try stage.script("prose", """
                printf 'THE-WORKER-SAID: ordinary text — with an em dash and a 🙂\\n'
                """))
                + sealedCeiling(67_108_864))
        let id = try #require(try ranInOrder(1, to: "prose", in: environment).first)

        let read = try readResource(from: environment, uri: transcriptAddress(id, "stdout"))

        #expect(read.contentEncoding == "none", "\(read.summary)")
        #expect(read.payloadBlob == nil, "\(read.summary)")
        let text = try #require(read.payloadText, "\(read.summary)")
        #expect(text.contains("THE-WORKER-SAID: ordinary text — with an em dash and a 🙂"), """
        text arrived mangled: \(read.summary)
        """)
        #expect(read.payloadMimeType?.hasPrefix("text/plain") == true, "\(read.summary)")
    }

    @Test func `hostile scalars reach the reader as the worker wrote them`() throws {
        // NOT escaped, and that is the decision rather than an omission. A
        // `*-display` value is a RENDERING of somebody else's words for a
        // reader; a transcript payload is the operational value, exactly as
        // `dispatch_output` serves it. Escaping here would make the two doors
        // disagree about what a worker said, and would do it silently.
        let environment = try stage.configured(
            stage.backend("hostile", running: try stage.script("hostile", """
                printf 'HOSTILE-BEGIN\\033[2J\\342\\200\\256\\342\\201\\246\\007HOSTILE-END\\n'
                """))
                + sealedCeiling(67_108_864))
        let id = try #require(try ranInOrder(1, to: "hostile", in: environment).first)

        let read = try readResource(from: environment, uri: transcriptAddress(id, "stdout"))
        let served = try #require(read.payload, "\(read.summary)")
        let text = String(decoding: served, as: UTF8.self)

        #expect(text.contains("HOSTILE-BEGIN"), """
        the worker's own markers are missing, so this row measures nothing: \(read.summary)
        """)
        #expect(text.contains("HOSTILE-END"), "\(read.summary)")
        #expect(served.contains(0x1B), """
        an escape byte the worker wrote was removed or rewritten — the payload is the \
        operational value and cowork edits nobody's bytes: \(read.summary)
        """)
        #expect(served.contains(0x07), "\(read.summary)")
        #expect(text.unicodeScalars.contains("\u{202E}"), """
        the right-to-left override the worker wrote is gone: \(read.summary)
        """)
        #expect(!text.contains("\\u{"), """
        the payload was rendered through the display escaper, which makes this door \
        disagree with `dispatch_output` about the same bytes: \(read.summary)
        """)
    }

    @Test func `a credential cowork resolved is absent from the address it sealed`() throws {
        let secret = RedactedCredential.cli
        let environment = try stage.creditedStation(
            "credited", worker: RedactionWorker.echoing(on: "stdout"), secret: secret)
        let id = try #require(try ranInOrder(1, to: "credited", in: environment).first)

        let read = try readResource(from: environment, uri: transcriptAddress(id, "stdout"))
        let served = try #require(read.payload, "\(read.summary)")
        let text = String(decoding: served, as: UTF8.self)

        // THE ANTI-VACUITY GUARD. A build that served an empty payload, refused
        // the address, or dropped the transcript satisfies the absence below
        // perfectly — and does it while looking exactly like a fix.
        #expect(text.contains(RedactedCredential.head), """
        the payload carries none of the marker the worker printed around the value, so \
        there was nothing here to redact and the absence below proves nothing: \
        \(read.summary)
        """)
        #expect(text.contains(RedactedCredential.tail), "\(read.summary)")

        let run = longestRun(of: secret, in: text)
        #expect(run == nil, """
        the address served \(run?.count ?? 0) bytes of the credential cowork resolved. A \
        second door onto the sealed bytes is not a way around clause 7: \
        \(around(run ?? "", in: text))
        """)
        // The FACT of the replacement travels beside the bytes, in the same word
        // `dispatch_output` uses. A count and never a sample — nothing about the
        // value's length, head or bytes rides with it.
        #expect(read["redactions"] == "1", """
        the read does not say a replacement happened, so a reader cannot tell a redacted \
        transcript from one that never held a credential: \(read.summary)
        """)
        #expect(longestRun(of: secret, in: read.summary) == nil, """
        the header itself quotes the value it removed: \(read.summary)
        """)
    }

    @Test func `nothing another caller wrote reaches the listing`() throws {
        // A resource's `name`, `title` and `description` are rendered by clients
        // in UI chrome whose escaping conventions cowork does not know. So the
        // listing carries COWORK'S OWN WORDS plus a minted identifier and a
        // channel name, and no prose from anybody else — which removes the
        // hostile-content class from this surface rather than escaping it.
        // Finding a dispatch by what it is FOR is `dispatch_list`, which renders
        // display values through the escaper built for exactly that.
        #expect(canaryIsAbsent)
        let environment = try stage.configured(
            stage.backend("labelled", running: try stage.script("labelled", "printf 'said\\n'"))
                + sealedCeiling(67_108_864))
        let hostileIntent = "HOSTILE-INTENT\u{202E}\u{0007}\u{001B}[2J"
        let hostileTag = "HOSTILE-TAG\u{2066}"

        let ran = try drain([
            { _ in .initialize }, { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": hostileIntent,
                          "task": "HOSTILE-TASK-TEXT: what the caller asked for",
                          "tags": [hostileTag],
                          "backend": "labelled", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 60]) },
        ], environment: environment)
        let id = minted(ran.replies, at: 2)

        let listed = try listResources(from: environment)
        #expect(listed.uris.contains(transcriptAddress(id, "stdout")), """
        the dispatch this row planted is not in the listing, so the absences below are \
        vacuous: \(listed.summary)
        """)

        for forbidden in ["HOSTILE-INTENT", "HOSTILE-TAG", "HOSTILE-TASK-TEXT"] {
            #expect(!listed.prose.contains(forbidden), """
            the listing carries prose another caller wrote (`\(forbidden)`). A resource \
            title is chrome, and cowork does not know how a client escapes it: \
            \(listed.prose.prefix(600))
            """)
        }
        for scalar in ["\u{202E}", "\u{2066}", "\u{0007}", "\u{001B}"] {
            #expect(!listed.prose.unicodeScalars.contains(Unicode.Scalar(scalar.unicodeScalars.first!)),
                    "a hostile scalar reached the listing: \(listed.prose.prefix(600))")
        }

        // And the same on the READ's header, which is cowork's own lines and
        // must stay that way: the only place another caller's bytes may appear
        // is the payload content item.
        let read = try readResource(from: environment, uri: transcriptAddress(id, "stdout"))
        for forbidden in ["HOSTILE-INTENT", "HOSTILE-TAG", "HOSTILE-TASK-TEXT"] {
            #expect(!read.summary.contains(forbidden), """
            another caller's prose reached the read header: \(read.summary)
            """)
        }
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.resources.a_transcript_resource_serves_bytes_not_prose
