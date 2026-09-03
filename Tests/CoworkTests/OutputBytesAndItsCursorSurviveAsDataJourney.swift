import Foundation
import Testing

/// `dispatch_output` IS BYTES, AND A ROUND TRIP THAT MANGLES THEM IS THE
/// FAILURE TO CATCH.
///
/// Every other tool answers with words. This one answers with whatever a worker
/// wrote — arbitrary bytes, not text — carried base64 under an explicit
/// encoding precisely because JSON cannot hold them as a string. So the data
/// view has exactly one job here and it is not a nicety: the payload has to
/// decode to the same bytes the text's payload decodes to, and the continuation
/// has to still resume.
///
/// Paging is TAIL-FIRST, because the end of an answer is the useful end. Two
/// pages read backwards therefore reassemble as `second + first`.
@Suite
struct OutputBytesAndItsCursorSurviveAsDataJourney {
    private let stage: JourneyStage

    init() throws { stage = try JourneyStage() }

    /// A worker that writes a payload with a byte no UTF-8 decoder will accept,
    /// so a view that quietly decoded and re-encoded it would be caught rather
    /// than merely suspected.
    private static let page = 64

    private func data(_ reply: [String: Any]?, _ what: String) throws -> [String: Any] {
        let reply = try #require(reply, "`\(what)` never answered")
        #expect(!reply.isError, "`\(what)` refused: \(reply.text)")
        return try #require(reply["structuredContent"] as? [String: Any],
                            "`\(what)` answered with no structured content: \(reply.text)")
    }

    /// The continuation the DATA published, handed straight back — which is
    /// the point of the second call: a cursor a caller could only get by
    /// parsing the text would not be a continuation the data view carries.
    private func publishedCursor(_ reply: [String: Any]?) -> String {
        let structured = reply?["structuredContent"] as? [String: Any]
        return structured?["cursor"] as? String ?? ""
    }

    /// The `content:` line's own value, read off the text.
    private func contentLine(_ text: String) -> String? {
        for line in text.split(separator: "\n", omittingEmptySubsequences: false)
        where line.hasPrefix("content: ") {
            return String(line.dropFirst("content: ".count))
        }
        return nil
    }

    //: @use-case:dispatch.output.a_pages_bytes_and_its_cursor_survive_as_data
    @Test func `the payload decodes to the same bytes and the cursor still resumes`() throws {
        #expect(canaryIsAbsent)
        // 260 bytes: `abcdefghij` twenty-five times, then a byte that is not
        // valid UTF-8 and a final marker, so a lossy path cannot pass.
        let worker = try stage.script("worker", """
            i=0
            while [ $i -lt 25 ]; do printf 'abcdefghij'; i=`expr $i + 1`; done
            printf '\\377END'
            """)
        let environment = try stage.configured(stage.backend("worker", running: worker))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "Read a worker's bytes back as data",
                          "task": "BYTES: a payload worth paging",
                          "backend": "worker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_output",
                               ["id": identifier(replies[2]), "source": "stdout",
                                "max_bytes": Self.page]) },
            // The cursor, handed back exactly as the DATA gave it.
            { replies in .call(id: 5, "dispatch_output",
                               ["id": identifier(replies[2]), "source": "stdout",
                                "max_bytes": Self.page,
                                "cursor": publishedCursor(replies[4])]) },
        ], environment: environment)

        let first = try data(replies[4], "dispatch_output")
        #expect(first["state"] as? String == "available", """
            nothing was served, so nothing about bytes was measured: \(replies[4]?.text ?? "")
            """)
        #expect(first["content-encoding"] as? String == "base64", "\(first)")

        // THE PAYLOAD, byte for byte the same in both views.
        let payload = try #require(first["content"] as? String,
                                   "the page carries no payload at all: \(first)")
        let firstText = try #require(replies[4]).text
        #expect(contentLine(firstText) == payload, """
            the text's payload and the data's payload are not the same bytes. This encoding is \
            cowork's own, so there is nothing here to render and nothing to escape — a view \
            that transformed it would be a page a caller cannot decode: \(first)
            """)
        let tail = try #require(Data(base64Encoded: payload), """
            the data's payload is not base64 at all: \(payload)
            """)
        #expect(tail.count == Self.page, "a page of \(Self.page) bytes: \(tail.count)")
        #expect(tail.suffix(4) == Data([0xFF]) + Data("END".utf8), """
            the last four bytes the worker wrote are `\\xFF` and `END`, and paging is TAIL-FIRST \
            — so a first page that does not end there is not the end of the channel: \(tail as NSData)
            """)

        // THE CONTINUATION, taken from the data and honoured by the server.
        let cursor = try #require(first["cursor"] as? String, """
            260 bytes will not fit one \(Self.page)-byte page, so a continuation is owed: \(first)
            """)
        #expect(!cursor.isEmpty)
        let second = try data(replies[5], "dispatch_output")
        #expect(second["state"] as? String == "available", """
            the cursor the DATA published was not one the server would take back: \
            \(replies[5]?.text ?? "")
            """)
        let earlierPayload = try #require(second["content"] as? String, "\(second)")
        let earlier = try #require(Data(base64Encoded: earlierPayload), "\(second)")
        #expect(earlier.count == Self.page, "\(earlier.count)")

        // Paging is tail-first, so the two pages reassemble backwards — and the
        // 0xFF byte is in there, unmangled, which is what a lossy round trip
        // could not manage.
        let read = earlier + tail
        #expect(read.count == Self.page * 2)
        #expect(read.contains(0xFF), """
            a byte no UTF-8 decoder accepts did not survive the round trip, so the payload has \
            been through a text path somewhere: \(read as NSData)
            """)
        #expect(canaryIsAbsent)
    }
}
