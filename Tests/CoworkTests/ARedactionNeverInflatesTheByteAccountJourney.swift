//: @use-case:dispatch.redaction.a_redaction_never_inflates_the_byte_account
import Foundation
import Testing

/// The journey for `dispatch.redaction.a_redaction_never_inflates_the_byte_account`.
///
/// `CaptureRing.freezeAndSnapshot` computes the loss by subtraction:
///
/// ```swift
///   bytesEvicted: read - UInt64(bytes.count)      // OutputCapture.swift:291
/// ```
///
/// A redaction marker is a different length from the value it replaced. Redact
/// on the wrong side of that line and cowork reports bytes evicted that were
/// never evicted — a dispatch that lost nothing is recorded as having lost
/// something, in the one field a reader uses to decide whether the tail they are
/// holding is the whole answer. ADR 020 forbids exactly that: loss is never
/// silent, and it is never invented either.
///
/// The worker writes a known number of bytes and no newline, so the true count
/// is arithmetic rather than observation.
///
/// ```
///   bytes-read       what the worker WROTE — unchanged by any redaction
///   bytes-evicted    what the RING dropped to stay bounded — zero here
///   bytes-retained   what is actually being served — the redacted length
/// ```
///
/// Held together by the third assertion: whatever `bytes-retained` says must be
/// the number of bytes the page actually hands over. A build that leaves
/// `bytes-retained` at the pre-redaction length reports more bytes than it
/// serves, and a caller paging through would walk off the end of a channel that
/// is shorter than it was told.
@Suite
struct ARedactionNeverInflatesTheByteAccountJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `the byte account stays true to what the worker wrote`() throws {
        #expect(canaryIsAbsent)
        let secret = RedactedCredential.cli
        let written = RedactedCredential.surrounded(secret).utf8.count
        let environment = try stage.creditedStation(
            "accounted", worker: RedactionWorker.echoing(on: "stdout"), secret: secret)

        let evidence = try redactionEvidence(
            backend: "accounted", task: "REDACTION-006: say back exactly what you were given",
            in: environment)
        let page = evidence.pages["stdout.bytes"] ?? ""
        let served = servedBytes(of: page)

        #expect(served != nil && !(served?.isEmpty ?? true), """
        the page served no bytes at all, so there is no account to check: \(page.prefix(400))
        """)

        #expect(field("bytes-read", in: page) == "\(written)", """
        the page says the worker wrote `\(field("bytes-read", in: page) ?? "nothing")` bytes; \
        it wrote \(written). `bytes-read` is what came off the descriptor and a redaction \
        changes nothing about it — a count taken after replacement is a lie about the \
        worker: \(page.prefix(400))
        """)
        #expect(field("bytes-evicted", in: page) == "0", """
        the page claims `bytes-evicted: \(field("bytes-evicted", in: page) ?? "?")` for \
        \(written) bytes against a ring far larger than that. Nothing was evicted; the \
        arithmetic at `OutputCapture.swift:291` subtracts the RETAINED count from the READ \
        count, so a redaction applied before it manufactures a loss that never happened: \
        \(page.prefix(400))
        """)
        #expect(field("bytes-retained", in: page) == "\(served?.count ?? -1)", """
        the page says it retains `\(field("bytes-retained", in: page) ?? "?")` bytes and \
        hands over \(served?.count ?? 0). A caller paging a channel is walking a length \
        this field gives them: \(page.prefix(400))
        """)

        // Red for the ordinary reason as well, so this row cannot pass on a
        // build that keeps a beautiful account of unredacted bytes. Checked on
        // the DECODED payload: in this view the bytes travel as base64, and a
        // search of the page text would find nothing however plain the value is.
        let payload = String(decoding: served ?? Data(), as: UTF8.self)
        let run = longestRun(of: secret, in: payload)
        #expect(run == nil, """
        the bytes this page served carry \(run?.count ?? 0) bytes of the credential, so its \
        account is an honest account of bytes that should not be there: \
        \(around(run ?? "", in: payload))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.redaction.a_redaction_never_inflates_the_byte_account
