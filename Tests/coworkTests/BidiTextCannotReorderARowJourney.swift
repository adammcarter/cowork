//: @use-case:dispatch.enumeration.bidi_text_cannot_reorder_a_row
import Foundation
import Testing

/// The journey for `dispatch.enumeration.bidi_text_cannot_reorder_a_row`.
///
/// Round 2's finding: escaping controls was never enough, because ordinary
/// Hebrew or Arabic letters reorder neighbouring ASCII through the bidi
/// algorithm itself — no control character required. So after escaping and
/// bounding, the renderer wraps EVERY untrusted field in its own FSI…PDI
/// frame, owned by cowork: the row's fixed syntax stays in an LTR context, and
/// a caller-supplied isolate is escaped like any other Cf, so the only ACTIVE
/// isolates on the wire are the renderer's own.
///
/// The claim is scoped honestly: inside a conforming bidi implementation an
/// isolated field cannot reorder its surroundings. A renderer that strips
/// isolates gets the weaker fallback — escaped controls, honest text, no
/// isolation — and the last test demonstrates that fallback rather than
/// claiming what a broken terminal cannot deliver.
@Suite
struct BidiTextCannotReorderARowJourney {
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

    /// The raw wire value of one display field — frame included, nothing
    /// stripped — because the frame IS the claim here.
    private func framed(_ row: ListedRow, _ field: String) throws -> String {
        try #require(row["\(field)-display"], "no \(field)-display line in \(row.fields)")
    }

    @Test func `every untrusted field is framed exactly once`() throws {
        try plant(PlantedRecord(id: plantedIdentifier(1),
                                task: "ESCAPE JOURNEY: an ordinary planted record",
                                workspacePath: "/tmp/escape-journey"),
                  under: records)
        try reserve(plantedIdentifier(2), under: records)

        let page = try listedPage(from: try stagedEnvironment(), maxRows: 20)
        let row = try #require(page.row(plantedIdentifier(1)), "\(page.raw)")

        for field in ["task", "workspace", "backend"] {
            let value = try framed(row, field)
            #expect(value.hasPrefix(firstStrongIsolate),
                    "\(field)-display does not open with the renderer's FSI: \(value.debugDescription)")
            #expect(value.hasSuffix(popDirectionalIsolate),
                    "\(field)-display does not close with the renderer's PDI: \(value.debugDescription)")
            let inside = String(value.dropFirst().dropLast())
            #expect(!inside.unicodeScalars.contains { $0 == "\u{2068}" || $0 == "\u{2069}" },
                    """
                        a raw isolate is INSIDE the frame — wrapped more than once, or a \
                        caller's isolate arrived active: \(value.debugDescription)
                        """)
        }
        // Frames are balanced across the whole page: every FSI the wire
        // carries is a renderer frame with its matching PDI.
        let opens = page.raw.unicodeScalars.filter { $0 == "\u{2068}" }.count
        let closes = page.raw.unicodeScalars.filter { $0 == "\u{2069}" }.count
        #expect(opens == closes, "\(opens) FSI against \(closes) PDI — a frame is unbalanced")
    }

    @Test func `caller supplied bidi controls arrive escaped inside the trusted frame`() throws {
        // Every control that could terminate, nest or alter cowork's
        // isolation, in one field: isolates, an embedding, an override, the
        // marks, and the Arabic letter mark.
        let hostile = "ESCAPE JOURNEY: \u{2066}\u{2067}\u{2068}\u{2069}\u{202A}\u{202E}"
            + "\u{200E}\u{200F}\u{61C} done"
        try plant(PlantedRecord(id: plantedIdentifier(1), task: hostile), under: records)

        let page = try listedPage(from: try stagedEnvironment(), maxRows: 20)
        let row = try #require(page.row(plantedIdentifier(1)), "\(page.raw)")
        let value = try framed(row, "task")

        #expect(String(value.dropFirst().dropLast())
            == "ESCAPE JOURNEY: " + #"\u{2066}\u{2067}\u{2068}\u{2069}\u{202A}\u{202E}"#
            + #"\u{200E}\u{200F}\u{61C} done"#,
                """
                    a caller's bidi controls must be visible escapes inside the frame, \
                    with only the renderer's own frame active: \(value.debugDescription)
                    """)
    }

    @Test func `plain rtl text is byte identical inside its frame`() throws {
        // UTS #55's exact adversarial shapes, no control character anywhere:
        // Latin identifiers, digits both European and Arabic, colons, quotes,
        // brackets, parentheses, slashes, and leading/trailing neutrals.
        let fixtures: [(rank: Int, task: String)] = [
            (1, "ESCAPE JOURNEY: תקן את auth.swift שורה 42"),
            (2, "ESCAPE JOURNEY: أصلح main() في القيمة ١٢٣"),
            (3, "ESCAPE JOURNEY: עברית (with brackets) [and more]: \"quoted\""),
            (4, "ESCAPE JOURNEY: مسار /usr/bin/env مع شرطة-مائلة"),
            (5, "ESCAPE JOURNEY: :;,. שוליים ניטרליים .,;:"),
        ]
        for fixture in fixtures {
            try plant(PlantedRecord(id: plantedIdentifier(fixture.rank), task: fixture.task),
                      under: records)
        }

        let page = try listedPage(from: try stagedEnvironment(), maxRows: 20)

        for fixture in fixtures {
            let row = try #require(page.row(plantedIdentifier(fixture.rank)), "\(page.raw)")
            let value = try framed(row, "task")
            #expect(byteIdentical(value,
                                  firstStrongIsolate + fixture.task + popDirectionalIsolate),
                    """
                        plain RTL is isolated, not mangled: byte-identical content inside \
                        one frame. Got \(value.debugDescription)
                        """)
        }
        // The fixed syntax around the fields never needs a frame to be
        // parseable: the id lines are exactly the planted identifiers.
        #expect(page.identifiers.sorted() == fixtures.map { plantedIdentifier($0.rank) }.sorted(),
                "RTL content disturbed the row structure itself: \(page.identifiers)")
    }

    @Test func `frame internal direction cases stay inside the isolate boundary`() throws {
        // The round-5 matrix: a leading escape then RTL, RTL then an escape,
        // neutrals only, mixed runs, paired brackets, numbers, and empty.
        // What is pinned is the WIRE: one frame, exact content, nothing
        // crossing it. Internal readability may change; the boundary may not.
        let fixtures: [(rank: Int, source: String, inside: String)] = [
            (1, "\u{1B}שלום", #"\u{1B}שלום"#),
            (2, "שלום\u{1B}", #"שלום\u{1B}"#),
            (3, " .,;: ", " .,;: "),
            (4, "abc עברית abc", "abc עברית abc"),
            (5, "(שלום) [עולם]", "(שלום) [עולם]"),
            (6, "١٢٣ 123", "١٢٣ 123"),
        ]
        for fixture in fixtures {
            try plant(PlantedRecord(id: plantedIdentifier(fixture.rank), task: fixture.source),
                      under: records)
        }
        // And an empty field: a dispatch with no workspace renders its own
        // words, and a frame that would confuse an empty content is part of
        // the matrix.
        try plant(PlantedRecord(id: plantedIdentifier(7),
                                task: "ESCAPE JOURNEY: no workspace here"),
                  under: records)

        let page = try listedPage(from: try stagedEnvironment(), maxRows: 20)

        for fixture in fixtures {
            let row = try #require(page.row(plantedIdentifier(fixture.rank)), "\(page.raw)")
            let value = try framed(row, "task")
            #expect(byteIdentical(value,
                                  firstStrongIsolate + fixture.inside + popDirectionalIsolate),
                    "rank \(fixture.rank): \(value.debugDescription)")
        }
        let bare = try #require(page.row(plantedIdentifier(7)), "\(page.raw)")
        #expect(bare.display("workspace") == "none applied",
                "the no-workspace words survive the framing decision: \(bare.fields)")
    }

    @Test func `stripping the trusted frames leaves the weaker fallback and no more`() throws {
        // The deliberately weaker promise for a renderer that ignores or
        // strips isolates: remove ONLY cowork's frames and what remains is
        // still one row per record with every caller control escaped — round-2
        // behaviour, no worse than before the slice. No claim about RTL
        // reordering is made here, and that absence is the point.
        try plant(PlantedRecord(id: plantedIdentifier(1),
                                task: "ESCAPE JOURNEY: עברית \u{202E}abc"),
                  under: records)
        try plant(PlantedRecord(id: plantedIdentifier(2),
                                task: "ESCAPE JOURNEY: ordinary"),
                  under: records)

        let page = try listedPage(from: try stagedEnvironment(), maxRows: 20)
        let stripped = page.raw
            .replacingOccurrences(of: firstStrongIsolate, with: "")
            .replacingOccurrences(of: popDirectionalIsolate, with: "")
        let reparsed = ListedPage(text: stripped, isError: false)

        #expect(reparsed.identifiers.sorted() == [1, 2].map(plantedIdentifier).sorted(),
                "removing the frames changed the row count: \(stripped)")
        #expect(reparsed.row(plantedIdentifier(1))?["task-display"]?
            .contains(#"\u{202E}"#) == true,
                "the caller's override is still a visible escape without the frames")
        #expect(!stripped.unicodeScalars.contains { $0 == "\u{202E}" },
                "a raw override was hiding behind the frames")
    }
}
//: @use-case:end dispatch.enumeration.bidi_text_cannot_reorder_a_row
