//: @use-case:dispatch.output.a_cursor_belongs_to_one_generation
import Foundation
import Testing

/// The journey for `dispatch.output.a_cursor_belongs_to_one_generation`.
///
/// Sealing removes the hard half of paging: the generation is immutable, so no
/// append can move a ceiling underneath a reader and no cursor can be
/// invalidated mid-read. It does not remove the other half. An immutable
/// generation is not an IMMORTAL one — a purge, a quota, or a person with a
/// shell can still take it away between two pages.
///
/// A token bound only to a dispatch and an offset would then resume against no
/// data at all, or worse, against a replacement generation's bytes at the same
/// offset. So the token names its generation, and a resume that cannot find
/// that generation says so in those words rather than answering like a
/// traversal that reached its end.
@Suite
struct AnOutputCursorNamesItsGenerationJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    /// A worker with enough to say that a small page cannot carry all of it.
    private func longAnswer(_ name: String) throws -> [String: String] {
        try stage.configured(stage.backend(name, running: try stage.script(name, """
        i=0
        while [ $i -lt 300 ]; do printf 'OUTPUT JOURNEY: line %s\\n' "$i"; i=$((i+1)); done
        """)))
    }

    private func dispatched(to backend: String, in environment: [String: String]) throws -> String {
        let ran = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "OUTPUT JOURNEY: say enough to page", "backend": backend,
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": replies[2]?.text ?? "", "timeout_seconds": 30]) },
        ], environment: environment)
        return try #require(ran.replies[2]).text
    }

    @Test func `a continuation into a generation that is gone reports the loss`() throws {
        #expect(canaryIsAbsent)
        let environment = try longAnswer("erasable")
        let id = try dispatched(to: "erasable", in: environment)

        let first = try outputPage(from: environment, id: id, source: "stdout", maxBytes: 256)
        let cursor = try #require(first.cursor, "one page did not hold it all: \(first.summary)")

        try? FileManager.default.removeItem(
            at: records.appendingPathComponent(id).appendingPathComponent("output"))

        let resumed = try outputPage(from: environment, id: id, source: "stdout", after: cursor)
        #expect(resumed.state != "available", """
        a generation that is not on the disk cannot have served this page: \(resumed.summary)
        """)
        #expect(resumed.reason == "generation_deleted", """
        an administrative loss, in those words. answering like the end of a traversal would \
        tell a caller they had read everything: \(resumed.summary)
        """)
        #expect(resumed.bytes == nil)
        #expect(canaryIsAbsent)
    }

    @Test func `a continuation from another dispatch is refused`() throws {
        let environment = try longAnswer("twodispatches")
        let mine = try dispatched(to: "twodispatches", in: environment)
        let theirs = try dispatched(to: "twodispatches", in: environment)

        let page = try outputPage(from: environment, id: mine, source: "stdout", maxBytes: 256)
        let cursor = try #require(page.cursor, "\(page.summary)")

        let crossed = try outputPage(from: environment, id: theirs, source: "stdout", after: cursor)
        #expect(crossed.isError, """
        one dispatch's continuation read another's bytes. the two answers are the same shape \
        and the same length, which is exactly why nothing but the token can tell them apart.
        """)
        #expect(crossed.raw.hasPrefix("refused: "), "\(crossed.summary)")
    }

    @Test func `a continuation for another channel is refused`() throws {
        // stdout and stderr are separate generations of bytes with separate
        // accounting. A position in one means nothing in the other, and reading
        // it as an offset would return whatever happened to be there.
        let environment = try longAnswer("crosschannel")
        let id = try dispatched(to: "crosschannel", in: environment)

        let page = try outputPage(from: environment, id: id, source: "stdout", maxBytes: 256)
        let cursor = try #require(page.cursor, "\(page.summary)")

        let crossed = try outputPage(from: environment, id: id, source: "stderr", after: cursor)
        #expect(crossed.isError, "\(crossed.summary)")
        #expect(crossed.raw.hasPrefix("refused: "), "\(crossed.summary)")
    }

    @Test func `an edited continuation is refused rather than interpreted`() throws {
        // A token is authenticated, not merely parsed. A build that read a
        // mutated cursor as a position would let a caller name a raw offset into
        // a file — which is the one thing an opaque token exists to prevent.
        let environment = try longAnswer("mutated")
        let id = try dispatched(to: "mutated", in: environment)

        let page = try outputPage(from: environment, id: id, source: "stdout", maxBytes: 256)
        let cursor = try #require(page.cursor, "\(page.summary)")
        let edited = String(cursor.dropLast()) + (cursor.hasSuffix("A") ? "B" : "A")

        let refused = try outputPage(from: environment, id: id, source: "stdout", after: edited)
        #expect(refused.isError, "an edited continuation was honoured: \(refused.summary)")
        #expect(refused.raw.hasPrefix("refused: "), "\(refused.summary)")
    }
}
//: @use-case:end dispatch.output.a_cursor_belongs_to_one_generation
