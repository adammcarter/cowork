//: @use-case:dispatch.output.the_output_tool_serves_sealed_pages_by_channel
import Foundation
import Testing

/// The journey for `dispatch.output.the_output_tool_serves_sealed_pages_by_channel`.
///
/// `status` hands back the last two thousand bytes of a worker's answer. That
/// was the whole retention budget, and for a worker that emits fifty megabytes
/// and fails it is the wrong two thousand bytes to be limited to. `output` is
/// the tool that reads the rest.
///
/// What it must NOT be is the other half of the design that five rounds of
/// review deleted. There is no live follow, no moving cursor, no
/// `since_sequence`, no turn filter and no content search — every one of those
/// generated a critical finding, and each is asserted refused below rather than
/// merely left unimplemented. Watching a running worker is `wait`'s job.
@Suite
struct TheOutputToolServesSealedPagesJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A worker whose answer is longer than one page and marked at both ends,
    /// so a traversal that loses the middle is visible rather than plausible.
    private func speaker(_ name: String) throws -> [String: String] {
        try stage.configured(stage.backend(name, running: try stage.script(name, """
        printf 'OUTPUT JOURNEY: the opening\\n'
        i=0
        while [ $i -lt 200 ]; do printf 'OUTPUT JOURNEY: line %s\\n' "$i"; i=$((i+1)); done
        printf 'OUTPUT JOURNEY: the conclusion\\n'
        """)))
    }

    private func dispatched(to backend: String, in environment: [String: String]) throws -> String {
        let replies = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "OUTPUT JOURNEY: say a page and a half", "backend": backend,
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
        ], environment: environment).replies
        return identifier(replies[2])
    }

    // MARK: What a client is told exists

    @Test func `output is served, and its schema is closed`() throws {
        let replies = try ask([.initialize, .initialized, .request(id: 2, method: "tools/list")],
                              environment: try speaker("served"))

        let tools = try #require(replies[2])
        let output = try #require(tools.tool("dispatch_output"), """
        a caller holding an identifier has no way to read past the status budget without \
        `output`. served instead: \(tools.toolNames)
        """)
        let schema = try #require(output["inputSchema"] as? [String: Any])
        #expect(schema["required"] as? [String] == ["id", "source"], """
        the channel is REQUIRED. cowork observed no chronology across two descriptors, so \
        a default channel would be cowork choosing which half of the answer you meant.
        """)
        #expect(schema["additionalProperties"] as? Bool == false,
                "a key nobody declared is a key nobody reads")

        let properties = try #require(schema["properties"] as? [String: Any])
        #expect(properties.keys.sorted() == ["cursor", "id", "max_bytes", "source", "view"])
        #expect((properties["max_bytes"] as? [String: Any])?["type"] as? String == "integer")
        #expect((properties["cursor"] as? [String: Any])?["type"] as? String == "string",
                "the continuation is a value the caller hands back exactly as it was given")
        #expect(output["description"] != nil, "a tool nobody can read is a tool nobody calls")
    }

    @Test(arguments: ["since_sequence", "follow", "contains", "turn", "limit"])
    func `an argument the design cut is refused rather than ignored`(key: String) throws {
        // Each of these names a feature that WAS in this design and was deleted:
        // live follow and moving cursors (v5), turn attribution (v2 and v3), and
        // content search, which is a binary-search oracle over redacted bytes.
        // Accepting one and quietly ignoring it is how a caller believes it is
        // watching a live worker while reading a frozen page.
        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, "dispatch_output",
                                     ["id": "d_never-existed", "source": "stdout", key: "1"])],
                              environment: try speaker("closed"))

        let refused = try #require(replies[2])
        #expect(refused.isError, "`\(key)` was accepted and quietly ignored")
        #expect(refused.text.hasPrefix("refused: "),
                "a caller can branch on this without reading English: \(refused.text)")
        #expect(!refused.text.contains("no such tool"), """
        the tool itself is unserved, so this refusal says nothing about the key. without \
        this line the test passes on a build that has no `output` at all: \(refused.text)
        """)
    }

    @Test(arguments: ["both", "all", "merged", "", "STDOUT"])
    func `a channel cowork did not observe is refused, never merged`(source: String) throws {
        // No merged chronological stream is offered, because cowork never
        // observed an ordering across two descriptors. A build that answered
        // `both` would be inventing the interleaving ADR 020 clause 2 forbids.
        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, "dispatch_output",
                                     ["id": "d_never-existed", "source": source])],
                              environment: try speaker("channels"))

        let refused = try #require(replies[2])
        #expect(refused.isError, "`\(source)` was read as a channel")
        #expect(refused.text.hasPrefix("refused: "), "\(refused.text)")
        #expect(!refused.text.contains("no such tool"),
                "an unserved tool refuses every channel, and proves nothing: \(refused.text)")
    }

    // MARK: Reading past the status budget

    @Test func `the whole answer is readable, in pages that end`() throws {
        #expect(canaryIsAbsent)
        let environment = try speaker("paged")
        let id = try dispatched(to: "paged", in: environment)

        let pages = try everyOutputPage(from: environment, id: id, source: "stdout",
                                        maxBytes: 512)
        #expect(pages.count > 1, "a page limit of 512 bytes over several kilobytes is more than one")
        #expect(pages.count < 40, "a traversal that reached the cap never advanced")
        #expect(pages.last?.cursor == nil,
                "the absence of a continuation is how a traversal ends")
        #expect(pages.allSatisfy({ $0.state == "available" }), "\(pages.last?.summary ?? "")")

        let whole = String(decoding: try everyOutputByte(from: environment, id: id,
                                                         source: "stdout", maxBytes: 512),
                           as: UTF8.self)
        #expect(whole.contains("OUTPUT JOURNEY: the opening"), """
        the opening is BEYOND the status budget, and reading it is the whole reason this \
        tool exists — status keeps two thousand bytes and this run said far more.
        """)
        #expect(whole.contains("OUTPUT JOURNEY: line 100"), "and nothing fell out of the middle")
        #expect(whole.contains("OUTPUT JOURNEY: the conclusion"))
        #expect(canaryIsAbsent)
    }

    @Test func `the first page is the end of the answer`() throws {
        // Tail-first, for the reason the retention scar records: a worker that
        // echoes its own prompt puts the caller's own words at the head, and the
        // failure is at the END essentially by definition.
        let environment = try speaker("tailfirst")
        let id = try dispatched(to: "tailfirst", in: environment)

        let first = try outputPage(from: environment, id: id, source: "stdout", maxBytes: 512)
        let opening = String(decoding: first.bytes ?? Data(), as: UTF8.self)
        #expect(opening.contains("OUTPUT JOURNEY: the conclusion"), "\(first.summary)")
        #expect(!opening.contains("OUTPUT JOURNEY: the opening"))
        #expect(first.cursor != nil, "and there is more of it to come")
    }

    @Test(arguments: [0, -1, 1_000_000_000])
    func `a page size that is not a page size is refused rather than guessed at`(
        limit: Int
    ) throws {
        // Zero returns nothing for ever, a negative one means nothing at all,
        // and a billion is a caller asking cowork to put the whole generation in
        // one message. Each of them has an obvious silent interpretation, and a
        // silent interpretation is a limit nobody chose.
        let environment = try speaker("bounds")
        let id = try dispatched(to: "bounds", in: environment)

        let page = try outputPage(from: environment, id: id, source: "stdout", maxBytes: limit)
        #expect(page.isError, "`max_bytes: \(limit)` was accepted: \(page.summary)")
        #expect(page.raw.hasPrefix("refused: "), "\(page.summary)")
        #expect(!page.raw.contains("no such tool"),
                "an unserved tool refuses every page size, and proves nothing: \(page.summary)")
    }

    /// The largest page `output` offers, spelled here rather than read from the
    /// build. A bound a test takes from the code under test is not a bound.
    private static let largestPage = 1_048_576

    @Test func `the largest page cowork offers is served rather than refused`() throws {
        // The ceiling is the last size a caller MAY name, not the first one
        // refused. A build that refused at the ceiling itself — `>=` where `>`
        // is written — passes every case above, because a zero, a negative and
        // a billion are all far away from the one byte that decides it.
        let environment = try speaker("ceiling")
        let id = try dispatched(to: "ceiling", in: environment)

        let page = try outputPage(from: environment, id: id, source: "stdout",
                                  maxBytes: Self.largestPage)

        #expect(!page.isError, """
        `max_bytes: \(Self.largestPage)` is the largest page cowork offers and it was refused, \
        so the largest page a caller may ask for is one nobody can ask for: \(page.summary)
        """)
        #expect(page.state == "available", "\(page.summary)")
        let served = String(decoding: page.bytes ?? Data(), as: UTF8.self)
        #expect(served.contains("OUTPUT JOURNEY: the opening"), """
        a page the size of the whole channel has to CARRY the whole channel — an accepted \
        call that served nothing is an empty answer wearing a success: \(page.summary)
        """)
        #expect(served.contains("OUTPUT JOURNEY: the conclusion"), "\(page.summary)")
        #expect(page.cursor == nil,
                "and nothing was left over to continue: \(page.summary)")
    }

    @Test func `one byte past the largest page is refused`() throws {
        // The other side of the same byte. Without it the bound could sit
        // anywhere above the ceiling and the test above would not notice.
        let environment = try speaker("overceiling")
        let id = try dispatched(to: "overceiling", in: environment)

        let page = try outputPage(from: environment, id: id, source: "stdout",
                                  maxBytes: Self.largestPage + 1)

        #expect(page.isError, """
            `max_bytes: \(Self.largestPage + 1)` is past the ceiling and was served: \
            \(page.summary)
            """)
        #expect(page.raw.hasPrefix("refused: "), "\(page.summary)")
        #expect(!page.raw.contains("no such tool"),
                "an unserved tool refuses every page size, and proves nothing: \(page.summary)")
    }

    @Test func `every page of one traversal names one generation`() throws {
        // Two reads of one dispatch must never be silently stitched from two
        // different generations. Naming it on every page is what lets a caller
        // see that they were not.
        let environment = try speaker("generation")
        let id = try dispatched(to: "generation", in: environment)

        let pages = try everyOutputPage(from: environment, id: id, source: "stdout",
                                        maxBytes: 512)
        let named = Set(pages.compactMap(\.generation))
        #expect(named.count == 1, "\(named)")
        let generation = try #require(named.first, "no page named a generation at all")
        #expect(generation.hasPrefix("g_"), "\(named)")
    }
}
//: @use-case:end dispatch.output.the_output_tool_serves_sealed_pages_by_channel
