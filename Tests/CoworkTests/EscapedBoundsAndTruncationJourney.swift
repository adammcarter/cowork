//: @use-case:dispatch.enumeration.the_bound_applies_to_the_escaped_text
import Foundation
import Testing

/// The journey for `dispatch.enumeration.the_bound_applies_to_the_escaped_text`.
///
/// The spike's trap: escaping INFLATES. 2048 ESC characters render as 12,288
/// bytes — six times the preview bound — so bounding the raw task and escaping
/// afterwards reopens the oversized-row dead end through the escape path. The
/// order is therefore a rule: the bound applies to the ESCAPED text, the
/// renderer emits indivisible tokens, and a token is appended only when ALL of
/// it fits. No post-render cut exists anywhere, which is what makes a partial
/// `\u{1` impossible rather than merely unlikely.
///
/// And the flags stay honest about the RAW values: `task-truncated` is true
/// exactly when not every raw scalar is represented — including a task that
/// fits raw and overflows escaped — while `task-bytes` still reports the raw
/// length.
@Suite
struct EscapedBoundsAndTruncationJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    private func stagedEnvironment() throws -> [String: String] {
        try stage.configured(
            stage.backend("escape_journey_talker",
                          running: try stage.script("talker",
                                                    "printf 'ESCAPE JOURNEY: spoke\\n'")))
    }

    /// Outer walls, exactly as the sibling bounds journey uses them: generous
    /// on purpose, because the real bounds live in `Listing.Bound` and the
    /// unit suite pins them exactly. An implementation that carries escape
    /// inflation into the page blows these by multiples, not by a little.
    private static let previewCeiling = 4 * 1024
    private static let workspaceCeiling = 2 * 1024
    private static let backendCeiling = 512
    private static let pageCeiling = 64 * 1024

    /// Fits RAW — exactly the preview bound — and overflows escaped sixfold.
    private static let escInflatingTask = String(repeating: "\u{1B}", count: 2048)

    @Test func `a task that fits raw but overflows escaped is truncated honestly`() throws {
        try plant(PlantedRecord(id: plantedIdentifier(1), task: Self.escInflatingTask),
                  under: records)

        let page = try listedPage(from: try stagedEnvironment(), maxRows: 20)
        let row = try #require(page.row(plantedIdentifier(1)), "\(page.raw)")
        let content = try #require(row.display("task"), "no task-display line: \(page.raw)")

        #expect(row["task-bytes"] == "2048",
                "the raw length, not the rendered one: \(row.fields)")
        #expect(row["task-truncated"] == "true",
                """
                    every raw byte would fit — but not every raw SCALAR is represented \
                    once escaping inflates, and that is the single meaning the flag has
                    """)
        #expect(content.utf8.count <= Self.previewCeiling,
                "the bound applies to the ESCAPED text: \(content.utf8.count) bytes came back")
        #expect(!content.isEmpty, "a bound honoured and a purpose defeated")
        #expect(content.replacingOccurrences(of: #"\u{1B}"#, with: "").isEmpty,
                """
                    the preview is whole `\u{5C}u{1B}` tokens and nothing else — no partial \
                    token, no stray byte: \(content.debugDescription)
                    """)
    }

    @Test func `a workspace that fits raw but overflows escaped is truncated honestly`() throws {
        // 601 raw bytes — comfortably inside any path bound — that render as
        // 1,201 bytes of doubled backslashes.
        let path = "/" + String(repeating: "\\", count: 600)
        try plant(PlantedRecord(id: plantedIdentifier(1),
                                task: "ESCAPE JOURNEY: a planted record",
                                workspacePath: path),
                  under: records)

        let page = try listedPage(from: try stagedEnvironment(), maxRows: 20)
        let row = try #require(page.row(plantedIdentifier(1)), "\(page.raw)")
        let content = try #require(row.display("workspace"),
                                   "no workspace-display line: \(page.raw)")

        #expect(row["workspace-truncated"] == "true",
                "a raw scalar was omitted, and the flag must say so: \(row.fields)")
        #expect(content.utf8.count <= Self.workspaceCeiling,
                "escape inflation broke the workspace bound: \(content.utf8.count) bytes")
        #expect(content.hasPrefix("/"),
                "the rendering is still the opening of the path: \(content.debugDescription)")
        let afterSlash = String(content.dropFirst())
        #expect(afterSlash.replacingOccurrences(of: #"\\"#, with: "").isEmpty,
                "whole `\\\\` tokens and nothing else: \(content.debugDescription)")
    }

    @Test func `a combining flood is bounded and never hangs the page`() throws {
        let flood = "a" + String(repeating: "\u{301}", count: 10_000)
        try plant(PlantedRecord(id: plantedIdentifier(1),
                                task: flood),
                  under: records)
        try plant(PlantedRecord(id: plantedIdentifier(2),
                                task: "ESCAPE JOURNEY: the record beside the flood"),
                  under: records)

        let page = try listedPage(from: try stagedEnvironment(), maxRows: 20)
        let row = try #require(page.row(plantedIdentifier(1)), "\(page.raw)")
        let content = try #require(row.display("task"), "no task-display line: \(page.raw)")

        #expect(content.utf8.count <= Self.previewCeiling,
                "one grapheme is not a bounded unit; scalars are: \(content.utf8.count) bytes")
        #expect(row["task-truncated"] == "true")
        #expect(row["task-bytes"] == "\(flood.utf8.count)")
        #expect(!content.contains("\u{FFFD}"),
                "the cut split a scalar and manufactured a replacement character")
        #expect(page.row(plantedIdentifier(2)) != nil,
                "and the flood did not take the page down with it")
    }

    /// Every untrusted field simultaneously hostile and at maximum expansion:
    /// escape-looking backslashes, separators followed by fake keys, ANSI,
    /// bidi controls, ordinary RTL, a combining flood and default-ignorables,
    /// all in one record.
    private static let everythingHostileTask = #"ESCAPE JOURNEY: \u{1B} looks escaped \\ "#
        + "\r\nid: d_ffffffff-0000-4000-8000-000000000000\n"
        + "\u{1B}[2J\u{1B}]0;owned\u{7}\u{202E}\u{2066}עברית مرحبا"
        + "x" + String(repeating: "\u{301}", count: 64)
        + "\u{200B}\u{FEFF}\u{200D}" + String(repeating: "\u{1B}", count: 2048)

    @Test func `a row with every field hostile at once stays one bounded row`() throws {
        let hostileBackend = String(repeating: "\\", count: 2048)
        let hostilePath = "/" + String(repeating: "\u{1B}", count: 1022)
        for rank in [1, 5, 9] {
            try plant(PlantedRecord(id: plantedIdentifier(rank),
                                    backend: hostileBackend,
                                    task: Self.everythingHostileTask,
                                    workspacePath: hostilePath),
                      under: records)
        }
        for rank in [2, 3, 4, 6, 7, 8, 10] {
            try plant(PlantedRecord(id: plantedIdentifier(rank),
                                    task: "ESCAPE JOURNEY: an ordinary planted record"),
                      under: records)
        }

        let pages = try everyListedPage(from: try stagedEnvironment(), maxRows: 2)
        let returned = everyListedIdentifier(pages)

        // The maximum row first, in the middle and last: returned wherever it
        // falls, the cursor advances past it, and the traversal ends.
        #expect(returned.sorted() == (1...10).map(plantedIdentifier).sorted(),
                "a hostile row was hidden or returned twice: \(returned)")
        #expect(Set(returned).count == returned.count)
        #expect(pages.last?.cursor == nil, "the traversal never ended")
        for page in pages {
            #expect(page.raw.utf8.count <= Self.pageCeiling,
                    "a page carrying escaped hostile rows is \(page.raw.utf8.count) bytes")
            #expect(!page.isError, "\(page.raw)")
        }

        let page = ListedPage(text: pages.map(\.raw).joined(separator: "\n"), isError: false)
        for rank in [1, 5, 9] {
            let row = try #require(page.row(plantedIdentifier(rank)), "\(page.raw)")
            let task = try #require(row.display("task"), "no task-display: \(row.fields)")
            let workspace = try #require(row.display("workspace"),
                                         "no workspace-display: \(row.fields)")
            let backend = try #require(row.display("backend"),
                                       "no backend-display: \(row.fields)")
            #expect(task.utf8.count <= Self.previewCeiling)
            #expect(workspace.utf8.count <= Self.workspaceCeiling)
            #expect(backend.utf8.count <= Self.backendCeiling)
            #expect(row["task-truncated"] == "true")
            #expect(row["workspace-truncated"] == "true")
            for (field, content) in [("task", task), ("workspace", workspace),
                                     ("backend", backend)] {
                #expect(!content.unicodeScalars.contains {
                    $0.value < 0x20 || $0.value == 0x7F || (0x80...0x9F).contains($0.value)
                        || $0 == "\u{202E}" || $0 == "\u{2066}"
                }, "\(field) carries a raw hostile scalar: \(content.debugDescription)")
            }
        }
        #expect(page.row("d_ffffffff-0000-4000-8000-000000000000") == nil,
                "the fake row inside the hostile task became a real one")
    }

    @Test func `no rendered field ever ends in a partial escape token`() throws {
        // Tasks built so the budget lands one byte short of, exactly on, and
        // one byte past a token boundary — the exact cuts a post-render
        // substring would mangle into `\u{1`. Filler of ordinary bytes, then
        // ESC tokens to the end.
        for (rank, filler) in [2035, 2036, 2037, 2041, 2042, 2043, 2046, 2047].enumerated() {
            try plant(PlantedRecord(id: plantedIdentifier(rank + 1),
                                    task: String(repeating: "f", count: filler)
                                        + String(repeating: "\u{1B}", count: 4)),
                      under: records)
        }

        let page = try listedPage(from: try stagedEnvironment(), maxRows: 20)

        for row in page.rows {
            let content = try #require(row.display("task"), "no task-display: \(row.fields)")
            let stripped = content
                .replacingOccurrences(of: #"\u{1B}"#, with: "")
                .replacingOccurrences(of: "f", with: "")
            #expect(stripped.isEmpty,
                    """
                        \(row.id) carries something that is neither filler nor a whole \
                        token — a partial escape at the cut: \(content.suffix(12))
                        """)
            #expect(!content.hasSuffix("\\"), "a dangling backslash: \(content.suffix(12))")
        }
    }
}
//: @use-case:end dispatch.enumeration.the_bound_applies_to_the_escaped_text
