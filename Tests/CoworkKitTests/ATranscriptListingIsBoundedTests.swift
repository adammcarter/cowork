import Foundation
import Testing

@testable import CoworkKit

/// `resources/list` takes a cursor and nothing else — no scope, no filter, no
/// row cap — so every bound on it is cowork's own decision, and this is where
/// they are held.
///
/// A journey cannot reach these: proving a hundred-transcript page bound over
/// the wire means starting a hundred and one real workers, which is a test about
/// process spawning. The wire's job is that the grammar and the cursor are real;
/// the RULE belongs here, against a root this file writes.
@Suite
struct ATranscriptListingIsBoundedTests {
    /// A root with `sealed` transcripts and, optionally, some that never sealed.
    private func root(sealed: Int, unsealed: Int = 0)
        throws -> (URL, FileSystemDispatchRecords, [String])
    {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cowork-resource-listing-\(UUID().uuidString)")
        let records = try FileSystemDispatchRecords(root: root)
        var listable: [String] = []
        for _ in 0..<sealed {
            let id = DispatchID()
            try records.write(DispatchRecord(id: id, backend: "helper", task: "check",
                                             workspace: nil,
                                             capture: .sealed(generation: "g_\(UUID().uuidString)")))
            listable.append(id.value)
        }
        for _ in 0..<unsealed {
            try records.write(DispatchRecord(id: DispatchID(), backend: "helper", task: "check",
                                             workspace: nil, capture: .active))
        }
        return (root, records, listable)
    }

    private func resources(_ records: FileSystemDispatchRecords, _ root: URL)
        -> TranscriptResources
    {
        TranscriptResources(records: records,
                            pages: OutputPages(records: records, root: root))
    }

    /// The bound is a NUMBER and not merely a name.
    ///
    /// Every other assertion in this file derives its expectation from
    /// `transcriptsPerPage`, so all of them stay green if the constant is
    /// raised to ten thousand — measured: setting it to 51 turned none of them
    /// red. That is the right shape for the loop, which is what those rows are
    /// about, and it leaves the constant itself unheld. This is the row that
    /// holds it: a "bound" that carries a machine's whole history in one answer
    /// is not one, whatever it is called.
    @Test func `the declared bound is small enough to be a bound`() {
        #expect(TranscriptResources.transcriptsPerPage <= 100, """
        a page of \(TranscriptResources.transcriptsPerPage) transcripts is \
        \(TranscriptResources.transcriptsPerPage * 2) resources in one answer, which is \
        not a bounded answer — `resources/list` has no argument a caller could use to \
        narrow it.
        """)
        #expect(TranscriptResources.transcriptsPerPage >= 1, """
        a page that can carry nothing never advances, whatever its cursor says.
        """)
        #expect(TranscriptResources.recordsExaminedPerPage
            >= TranscriptResources.transcriptsPerPage, """
        the walk gives up looking before it could fill a page, so a root of sealed work \
        pages one call at a time for no reason.
        """)
    }

    @Test func `one page carries the bound and no more, and says there is more`() throws {
        // Exactly one past the bound: the smallest root that can tell a build
        // which stops AT the bound from one that stops NEAR it.
        let want = TranscriptResources.transcriptsPerPage
        let (root, records, listable) = try root(sealed: want + 1)
        defer { try? FileManager.default.removeItem(at: root) }

        let page = try resources(records, root).page()

        #expect(page.resources.count == want * 2, """
        a page carried \(page.resources.count) resources where the bound is \(want) \
        transcripts — two channels each.
        """)
        let cursor = try #require(page.nextCursor, """
        the page left a transcript unlisted and offered no continuation, which reads to a \
        caller as "that is all there is".
        """)

        let second = try resources(records, root).page(after: cursor)
        #expect(second.resources.count == 2, "\(second.resources.count) on the second page")
        #expect(second.nextCursor == nil, """
        a continuation was offered past the last transcript: a traversal ends by NOT \
        offering one.
        """)

        // Between them: everything, once.
        let seen = Set((page.resources + second.resources).map(\.uri))
        #expect(seen.count == (want + 1) * 2, "the two pages overlap or omit: \(seen.count)")
        for id in listable {
            #expect(seen.contains(TranscriptResources.address(of: DispatchID(value: id),
                                                              .standardOutput)),
                    "\(id) never appeared across the traversal")
        }
    }

    @Test func `a root under the bound is one page and no continuation`() throws {
        let (root, records, _) = try root(sealed: 3)
        defer { try? FileManager.default.removeItem(at: root) }

        let page = try resources(records, root).page()

        #expect(page.resources.count == 6)
        #expect(page.nextCursor == nil, """
        a continuation into nothing tells a caller to make a call that can only come back \
        empty.
        """)
    }

    @Test func `only a transcript that sealed is listed`() throws {
        let (root, records, listable) = try root(sealed: 2, unsealed: 5)
        defer { try? FileManager.default.removeItem(at: root) }

        let page = try resources(records, root).page()

        #expect(page.resources.count == 4, """
        a dispatch with nothing sealed behind it was published as readable: \
        \(page.resources.map(\.uri))
        """)
        let listed = Set(page.resources.map(\.uri))
        for id in listable {
            #expect(listed.contains(TranscriptResources.address(of: DispatchID(value: id),
                                                                .standardOutput)))
        }
    }

    @Test func `a root of unsealed work is walked under a budget, not walked whole`() throws {
        // The failure this bound exists for: a filter that matches nothing turns
        // an unbounded root into an unbounded call. The answer is an EMPTY page
        // WITH a continuation — progress, not the stall — exactly as
        // `dispatch_list`'s filtered walk answers it.
        let budget = TranscriptResources.recordsExaminedPerPage
        let (root, records, _) = try root(sealed: 0, unsealed: budget + 5)
        defer { try? FileManager.default.removeItem(at: root) }

        let page = try resources(records, root).page()

        #expect(page.resources.isEmpty)
        let cursor = try #require(page.nextCursor, """
        the call walked a whole root of unsealed work and reported the end of a traversal, \
        so a caller is told there are no transcripts when nothing was established.
        """)
        let second = try resources(records, root).page(after: cursor)
        #expect(second.resources.isEmpty)
        #expect(second.nextCursor == nil, """
        the second call did not finish the remaining \(5) records, so the walk is not \
        advancing under its own cursor.
        """)
    }

    @Test func `the listing carries cowork's own words and nothing else`() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cowork-resource-prose-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let records = try FileSystemDispatchRecords(root: root)
        let hostile = "HOSTILE\u{202E}\u{0007}"
        try records.write(DispatchRecord(id: DispatchID(), backend: hostile, task: hostile,
                                         workspace: nil,
                                         capture: .sealed(generation: "g_\(UUID().uuidString)"),
                                         intent: hostile, tags: [hostile]))

        let page = try resources(records, root).page()
        let prose = page.resources.flatMap { [$0.name, $0.title, $0.description, $0.mimeType] }
            .joined(separator: "\n")

        #expect(page.resources.count == 2, "nothing was listed, so this proves nothing")
        #expect(!prose.contains("HOSTILE"), """
        another caller's prose reached a resource label: \(prose)
        """)
        #expect(!prose.unicodeScalars.contains("\u{202E}"), "\(prose)")
        #expect(!prose.unicodeScalars.contains("\u{0007}"), "\(prose)")
    }

    @Test(arguments: [
        "", "not-a-cursor", "d_00000000-0000-4000-8000-000000000000",
        // A well-formed token of ANOTHER surface's grammar. `dispatch_list`'s
        // walk and this one both resume after an identifier, and a token one
        // accepted from the other would resume a different question.
        "Y3ctbGlzdC0xCi90bXAKZF8wMDAwMDAwMC0wMDAwLTQwMDAtODAwMC0wMDAwMDAwMDAwMDA",
    ])
    func `a continuation cowork did not mint is refused by name`(token: String) throws {
        let (root, records, _) = try root(sealed: 2)
        defer { try? FileManager.default.removeItem(at: root) }

        #expect(throws: TranscriptResources.Refused.self) {
            _ = try resources(records, root).page(after: token)
        }
    }

    @Test func `a continuation minted over one root is refused by another`() throws {
        let (first, firstRecords, _) = try root(sealed: TranscriptResources
            .transcriptsPerPage + 1)
        let (second, secondRecords, _) = try root(sealed: 2)
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }

        let cursor = try #require(try resources(firstRecords, first).page().nextCursor)
        #expect(throws: TranscriptResources.Refused.self) {
            _ = try resources(secondRecords, second).page(after: cursor)
        }
    }
}
