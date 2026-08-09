import Foundation
import Testing

/// A provider offering more than one answer can carry is bounded the way `list`
/// already bounds a listing — 32 KB, "small enough that a page is always an
/// answer rather than a dump" — and the bound falls on a ROW BOUNDARY.
///
/// ```
///   BOUNDED    the answer is at most one page, however much the provider
///              offers. An unbounded answer is a dump a caller cannot read and
///              a transport this repo's own tools do not have.
///
///   WHOLE      every `model-id` in it is an id the provider actually listed,
///              byte for byte. A page cut mid-line hands the caller half an
///              identifier — and an id is a value they feed straight back into
///              `dispatch`, so half of one names nothing at all.
/// ```
///
/// The second is the assertion that matters. A build that took 32 KB of rendered
/// text and cut it satisfies the first and fails every caller: the last id on
/// the page is a prefix of a real one, which is indistinguishable from a real
/// short id and will be dispatched against.
///
/// **The continuation grammar is not pinned here**, because the design does not
/// name one — it names the bound and the idiom (`list`'s `cursor:` line). What
/// this row fixes is the bound and the row boundary; whichever way the rest of
/// the answer is reached, no page may carry a fragment.
@Suite
struct ACataloguePagesRatherThanCuttingJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// The bound `list` already uses, spelled here rather than imported: a
    /// journey that read the constant out of the build could not fail when the
    /// build changed it.
    private static let pageBytes = 32 * 1024

    /// A suffix every id ends with. A page cut mid-line loses it, which is what
    /// makes "no fragment" checkable without knowing where the cut would fall.
    private static let tail = "-TAIL9f31"

    /// Three thousand ids: comfortably more than one page of `model-id` lines,
    /// and small enough to send over the loopback inside a journey's patience.
    private static let offered = (0..<3000).map { "catalogue/model-\($0)\(tail)" }

    @Test func `bounds a large listing at one page and never mid-row`() throws {
        #expect(canaryIsAbsent)
        let endpoint = try StubEndpoint(stage, named: "generous",
                                        replying: modelsResponse(rawIDs: Self.offered))
        try endpoint.start()
        defer { endpoint.stop() }
        let environment = try stage.catalogueConfigured(
            stage.providerRow("served", port: endpoint.port))

        let answer = try catalogueAnswer(from: environment)

        #expect(!answer.isError, """
        a provider with three thousand models produced an error rather than a page: \
        \(answer.raw.prefix(600))
        """)
        #expect(!answer.modelIDs.isEmpty, """
        nothing was rendered at all, so neither claim below is about a page: \
        \(answer.raw.prefix(600))
        """)
        #expect(answer.raw.utf8.count <= Self.pageBytes, """
        the answer is \(answer.raw.utf8.count) bytes. The bound is \(Self.pageBytes) — the one \
        `list` already keeps — and an answer that ignores it is a dump rather than an answer.
        """)
        #expect(answer.modelIDs.count < Self.offered.count, """
        every one of \(Self.offered.count) ids fitted in \(answer.raw.utf8.count) bytes, so this \
        listing never crossed the bound and proves nothing about paging.
        """)
        let known = Set(Self.offered)
        let strangers = answer.modelIDs.filter { !known.contains($0) }
        #expect(strangers.isEmpty, """
        \(strangers.count) rendered id(s) are not ids the provider listed — the page was cut \
        through a line: \(strangers.suffix(3))
        """)
        #expect(answer.modelIDs.allSatisfy { $0.hasSuffix(Self.tail) }, """
        an id lost its tail, so the page ends inside an identifier. A caller cannot tell a \
        fragment from a short name, and will dispatch against it: \
        \(answer.modelIDs.suffix(2))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `keeps every line of a page inside the grammar`() throws {
        // The other half of "a page is always a whole number of rows": not just
        // that ids survive, but that nothing on the page is a partial LINE. Every
        // non-blank line is `key: value` with a key the grammar declares — a cut
        // anywhere else leaves a line no reader can parse and no journey can see.
        #expect(canaryIsAbsent)
        let endpoint = try StubEndpoint(stage, named: "generous-lines",
                                        replying: modelsResponse(rawIDs: Self.offered))
        try endpoint.start()
        defer { endpoint.stop() }
        let environment = try stage.catalogueConfigured(
            stage.providerRow("served", port: endpoint.port))

        let answer = try catalogueAnswer(from: environment)

        let declared = ["backend-id: ", "listing: ", "listing-fault: ", "model-count: ",
                        "model-id: ", "cursor: "]
        let foreign = answer.raw.split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
            .filter { line in !declared.contains(where: { line.hasPrefix($0) }) }
        #expect(foreign.isEmpty, """
        \(foreign.count) line(s) on the page are not lines the grammar declares. A page cut \
        anywhere but a line boundary produces exactly this, and a reader that skipped them \
        could not see it: \(foreign.prefix(3))
        """)
        #expect(canaryIsAbsent)
    }
}
