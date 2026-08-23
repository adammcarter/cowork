@testable import CoworkKit
import Foundation
import Testing

/// The escaped-list rendering rules (the 2026-08-05 list-escaping design, v5),
/// held against the REAL row constructors: records written to a real store,
/// projected by a real `Listing`, read off `DispatchRow.rendered`. Deliberately
/// not a walker unit — the walker does not exist yet, and when it does, these
/// tests are what it must satisfy through the surface every reader actually
/// uses.
///
/// The escape profile is computed here INDEPENDENTLY from
/// `Unicode.Scalar.Properties`, and the canonical grammar is spelled here
/// independently too, so the suite can disagree with the build — which is the
/// entire value of a red suite. The same computation doubles as the
/// Unicode-table drift signal: a toolchain upgrade that moves a scalar between
/// classes fails the exhaustive test and a named fixture with the scalar and
/// its classification visible, rather than drifting silently.
@Suite
struct EscapedListRenderingTests {
    private let root: URL

    init() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("escaped-rendering-\(UUID().uuidString)")
    }

    // MARK: The independent profile and grammar

    /// The v5 escape profile, computed from the toolchain's own property
    /// tables and NOTHING from the build under test: Cc, Cf, Zl, Zp,
    /// Default_Ignorable_Code_Point, noncharacters, and the literal backslash.
    private func requiresEscape(_ scalar: Unicode.Scalar) -> Bool {
        if scalar == "\\" { return true }
        let properties = scalar.properties
        if properties.isDefaultIgnorableCodePoint || properties.isNoncharacterCodePoint {
            return true
        }
        switch properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator: return true
        default: return false
        }
    }

    /// The canonical token: `\\` for backslash, else `\u{HEX}` — uppercase,
    /// no leading zeroes.
    private func escapeToken(_ scalar: Unicode.Scalar) -> String {
        scalar == "\\" ? #"\\"#
            : #"\u{"# + String(scalar.value, radix: 16, uppercase: true) + "}"
    }

    /// What a whole text must render as when nothing is truncated.
    private func expectedRendering(_ text: String) -> String {
        var rendered = ""
        for scalar in text.unicodeScalars {
            if requiresEscape(scalar) {
                rendered += escapeToken(scalar)
            } else {
                rendered.unicodeScalars.append(scalar)
            }
        }
        return rendered
    }

    /// Equality over BYTES: Swift's `==` on strings is canonical equivalence,
    /// and a renderer that normalised a caller's text would pass `==` while
    /// failing the byte-identical promise.
    private func byteIdentical(_ a: String?, _ b: String) -> Bool {
        guard let a else { return false }
        return Array(a.utf8) == Array(b.utf8)
    }

    /// The strict test decoder: accepts ONLY the canonical grammar, and maps a
    /// rendered field back to exactly one source text. `nil` is a defect —
    /// a partial token, a lowercase or zero-padded escape, an escape of a
    /// scalar outside the profile, or a raw unsafe scalar in the output.
    private func decodedCanonically(_ rendered: String) -> String? {
        let scalars = Array(rendered.unicodeScalars)
        var out = String.UnicodeScalarView()
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            guard scalar == "\\" else {
                guard !requiresEscape(scalar) else { return nil }
                out.append(scalar)
                index += 1
                continue
            }
            guard index + 1 < scalars.count else { return nil }
            if scalars[index + 1] == "\\" {
                out.append("\\")
                index += 2
                continue
            }
            guard scalars[index + 1] == "u", index + 2 < scalars.count,
                  scalars[index + 2] == "{" else { return nil }
            var hex = ""
            var cursor = index + 3
            while cursor < scalars.count, scalars[cursor] != "}" {
                hex.unicodeScalars.append(scalars[cursor])
                cursor += 1
            }
            guard cursor < scalars.count,
                  !hex.isEmpty, hex.count <= 6,
                  hex.allSatisfy({ "0123456789ABCDEF".contains($0) }),
                  hex.count == 1 || hex.first != "0",
                  let value = UInt32(hex, radix: 16),
                  let decoded = Unicode.Scalar(value),
                  requiresEscape(decoded)
            else { return nil }
            out.append(decoded)
            index = cursor + 1
        }
        return String(out)
    }

    // MARK: Real records, the fast way

    /// `d_` + a UUID-shaped body sorting by `rank` — the store's own layout,
    /// written directly so a fixture costs a file and not an fsync.
    private func identifier(_ rank: Int) -> String {
        String(format: "d_%08x-0000-4000-8000-000000000000", rank)
    }

    private func plantRecord(_ rank: Int, task: String,
                             backend: String = "escape_unit",
                             workspacePath: String? = nil,
                             state: String = "succeeded",
                             verdictState: String = "succeeded",
                             verdictStrength: String = "exit_code_only",
                             settlement: String = "complete",
                             generation: Int = 1) throws {
        let id = identifier(rank)
        var stored: [String: Any] = [
            "version": 3, "id": id, "backend": backend, "task": task,
            "state": state, "generation": generation,
            "containment": "unchecked", "sawEOF": "unknown", "settlement": settlement,
            "verdictState": verdictState, "verdictStrength": verdictStrength,
        ]
        if let workspacePath {
            stored["workspacePath"] = workspacePath
            stored["workspaceDevice"] = 1
            stored["workspaceInode"] = 2
        }
        let directory = root.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: directory,
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let encoded = try JSONSerialization.data(withJSONObject: stored)
        try encoded.write(to: directory.appendingPathComponent("record.json"))
    }

    /// Every row of a full traversal through the real `Listing`.
    private func listedRows() throws -> [DispatchRow] {
        let listing = Listing(records: try FileSystemDispatchRecords(root: root))
        var rows: [DispatchRow] = []
        var cursor: String?
        for _ in 0..<5000 {
            let page = try listing.page(after: cursor)
            rows += page.rows
            guard let next = page.nextCursor else { return rows }
            cursor = next
        }
        Issue.record("the traversal never ended — a cursor stopped advancing")
        return rows
    }

    private func row(_ rank: Int, in rows: [DispatchRow]) throws -> DispatchRow {
        try #require(rows.first { $0.id == identifier(rank) },
                     "the row for rank \(rank) never came back")
    }

    // MARK: Reading a rendered row

    private func renderedLines(of row: DispatchRow) -> [(key: String, value: String)] {
        row.rendered.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            guard let colon = line.firstIndex(of: ":") else { return (String(line), "") }
            let key = String(line[line.startIndex..<colon])
            var value = String(line[line.index(after: colon)...])
            if value.hasPrefix(" ") { value.removeFirst() }
            return (key, value)
        }
    }

    private func field(of row: DispatchRow, _ key: String) -> String? {
        renderedLines(of: row).first { $0.key == key }?.value
    }

    /// The framed wire value of a display field.
    private func framedValue(of row: DispatchRow, _ name: String) throws -> String {
        try #require(field(of: row, "\(name)-display"),
                     "no \(name)-display line in: \(row.rendered)")
    }

    /// Its content, with one renderer-owned FSI…PDI frame stripped over
    /// SCALARS when both halves are present.
    private func content(of row: DispatchRow, _ name: String) throws -> String {
        let value = try framedValue(of: row, name)
        var scalars = Array(value.unicodeScalars)
        guard scalars.count >= 2, scalars.first == "\u{2068}", scalars.last == "\u{2069}"
        else { return value }
        scalars.removeFirst()
        scalars.removeLast()
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    // MARK: The grammar of the row itself

    @Test func `renders the display grammar and none of the old keys`() throws {
        try plantRecord(1, task: "an ordinary task", workspacePath: "/tmp/escape-unit")

        let planted = try row(1, in: try listedRows())
        let keys = renderedLines(of: planted).map(\.key)

        #expect(keys == ["id", "backend-display", "state", "generation", "verdict",
                         "containment", "settlement", "persistence", "intent-display",
                         "task-display", "task-bytes", "task-truncated",
                         "workspace-display", "workspace-truncated"],
                "the grammar, in order, exactly: \(keys)")
        for removed in ["task", "workspace", "backend"] {
            #expect(!keys.contains(removed),
                    "the old `\(removed):` key is still emitted — removed means removed")
        }
    }

    // MARK: The profile, exhaustively

    /// Every valid Unicode scalar, either escaped or byte-identical, decided
    /// by the independent predicate — and round-tripped back through the
    /// strict decoder. This is also the drift signal: a toolchain whose
    /// tables move a scalar fails here with the scalar named.
    @Test func `escapes every profile scalar and preserves every other exactly`() throws {
        let all = (UInt32(0)...0x10FFFF).compactMap { Unicode.Scalar($0) }
        let unsafeScalars = all.filter { requiresEscape($0) }
        let safeScalars = all.filter { !requiresEscape($0) }

        // Chunked so every chunk renders whole: safe scalars are at most 4
        // bytes each against the 2048-byte preview bound; unsafe tokens at
        // most 10.
        var chunks: [Int: [Unicode.Scalar]] = [:]
        var rank = 0
        for group in stride(from: 0, to: unsafeScalars.count, by: 200) {
            rank += 1
            chunks[rank] = Array(unsafeScalars[group..<min(group + 200, unsafeScalars.count)])
        }
        for group in stride(from: 0, to: safeScalars.count, by: 500) {
            rank += 1
            chunks[rank] = Array(safeScalars[group..<min(group + 500, safeScalars.count)])
        }
        for (rank, chunk) in chunks {
            var task = String.UnicodeScalarView()
            task.append(contentsOf: chunk)
            try plantRecord(rank, task: String(task))
        }

        let rows = try listedRows()
        #expect(rows.count == chunks.count,
                "\(chunks.count) records came back as \(rows.count) rows")

        for (rank, chunk) in chunks {
            var source = String.UnicodeScalarView()
            source.append(contentsOf: chunk)
            let text = String(source)
            let planted = try row(rank, in: rows)
            let rendered = try content(of: planted, "task")
            let expected = expectedRendering(text)
            if !byteIdentical(rendered, expected) {
                let diagnosis = firstDivergence(chunk, rendered: rendered)
                Issue.record("""
                    chunk \(rank) diverged from the profile: \(diagnosis)
                    """)
            }
            #expect(field(of: planted, "task-truncated") == "false",
                    "a chunk sized to fit whole was truncated: rank \(rank)")
            #expect(byteIdentical(decodedCanonically(rendered), text),
                    "chunk \(rank) does not decode back to its source")
        }
    }

    /// Which scalar went wrong, said plainly: its value, its classification
    /// under the independent predicate, and what was found instead. Walked
    /// over BYTES, so a combining mark beside the divergence cannot blur it.
    private func firstDivergence(_ chunk: [Unicode.Scalar], rendered: String) -> String {
        let bytes = Array(rendered.utf8)
        var offset = 0
        for scalar in chunk {
            let token = requiresEscape(scalar) ? escapeToken(scalar) : String(scalar)
            let expected = Array(token.utf8)
            guard offset + expected.count <= bytes.count,
                  Array(bytes[offset..<(offset + expected.count)]) == expected else {
                let properties = scalar.properties
                let found = Data(bytes.dropFirst(offset).prefix(12))
                return "U+\(String(scalar.value, radix: 16, uppercase: true)) "
                    + "(category \(properties.generalCategory), "
                    + "defaultIgnorable \(properties.isDefaultIgnorableCodePoint), "
                    + "noncharacter \(properties.isNoncharacterCodePoint)) — expected "
                    + "\(token.debugDescription) at byte \(offset), got "
                    + "\(found.map { String(format: "%02X", $0) }.joined(separator: " "))"
            }
            offset += expected.count
        }
        return "the rendering has \(bytes.count - offset) trailing bytes beyond the "
            + "expected text: \(String(rendered.suffix(12)).debugDescription)"
    }

    /// The named members of the profile, pinned one by one so table drift or a
    /// predicate mistake fails a NAMED case. These guard the independent
    /// predicate itself — they hold today and must keep holding.
    @Test func `keeps every named fixture inside the profile`() {
        let named: [(String, Unicode.Scalar)] = [
            ("NUL", "\u{0}"), ("TAB", "\u{9}"), ("LF", "\u{A}"), ("CR", "\u{D}"),
            ("ESC", "\u{1B}"), ("DEL", "\u{7F}"), ("NEL", "\u{85}"),
            ("LINE SEPARATOR", "\u{2028}"), ("PARAGRAPH SEPARATOR", "\u{2029}"),
            ("LRM", "\u{200E}"), ("RLM", "\u{200F}"), ("ALM", "\u{61C}"),
            ("LRE", "\u{202A}"), ("RLO", "\u{202E}"),
            ("LRI", "\u{2066}"), ("RLI", "\u{2067}"), ("FSI", "\u{2068}"),
            ("PDI", "\u{2069}"),
            ("INVISIBLE TIMES", "\u{2062}"), ("CGJ", "\u{34F}"),
            ("SOFT HYPHEN", "\u{AD}"),
            ("HANGUL CHOSEONG FILLER", "\u{115F}"),
            ("HANGUL JUNGSEONG FILLER", "\u{1160}"),
            ("HANGUL FILLER", "\u{3164}"),
            ("HALFWIDTH HANGUL FILLER", "\u{FFA0}"),
            ("VS1", "\u{FE00}"), ("VS16", "\u{FE0F}"), ("TAG", "\u{E0001}"),
            ("ZWJ", "\u{200D}"), ("ZWNJ", "\u{200C}"), ("ZWSP", "\u{200B}"),
            ("WORD JOINER", "\u{2060}"), ("BOM", "\u{FEFF}"),
            // Constructed, not written: Swift's LITERAL grammar refuses a
            // noncharacter escape even though the scalar itself is valid and
            // a String can carry it — which is itself why they stay in the
            // profile.
            ("NONCHARACTER FDD0", Unicode.Scalar(0xFDD0)!),
            ("NONCHARACTER FFFE", Unicode.Scalar(0xFFFE)!),
            ("NONCHARACTER 10FFFF", Unicode.Scalar(0x10FFFF)!),
            ("BACKSLASH", "\\"),
        ]
        for (name, scalar) in named {
            #expect(requiresEscape(scalar),
                    """
                        \(name) (U+\(String(scalar.value, radix: 16, uppercase: true))) \
                        left the escape profile — category \
                        \(scalar.properties.generalCategory): if the toolchain's Unicode \
                        tables moved it, that movement must be a decision, not drift
                        """)
        }
        for (name, scalar) in [("a", "a"), ("é", "é"), ("日", "日"), ("😀", "😀"),
                               ("EM DASH", "—"), ("HEBREW QOF", "ק"), ("ARABIC MEEM", "م"),
                               ("COMBINING ACUTE", "\u{301}")] as [(String, Unicode.Scalar)] {
            #expect(!requiresEscape(scalar),
                    "\(name) entered the escape profile, and ordinary text became unreadable")
        }
    }

    // MARK: Tokens against the budget

    /// Every attainable token width against the workspace budget, one byte
    /// short, exactly at, and one byte past. Whole-token appending decides all
    /// three: the token is either entirely there or entirely absent, and the
    /// truncation flag reports the raw scalar that was or was not represented.
    @Test func `appends a token only when all of it fits`() throws {
        let workspaceBudget = Listing.Bound.workspacePathBytes
        let tokens: [(name: String, source: String, rendered: String)] = [
            ("two-byte utf8", "é", "é"),
            ("three-byte utf8", "日", "日"),
            ("four-byte utf8", "🌍", "🌍"),
            ("backslash", "\\", #"\\"#),
            ("five-byte escape", "\u{0}", #"\u{0}"#),
            ("six-byte escape", "\u{1B}", #"\u{1B}"#),
            ("seven-byte escape", "\u{61C}", #"\u{61C}"#),
            ("eight-byte escape", "\u{2028}", #"\u{2028}"#),
            ("nine-byte escape", "\u{E0001}", #"\u{E0001}"#),
            ("ten-byte escape", "\u{10FFFF}", #"\u{10FFFF}"#),
        ]

        var rank = 0
        var cases: [(rank: Int, name: String, expected: String, truncated: Bool)] = []
        for token in tokens {
            let width = token.rendered.utf8.count
            for slack in [width - 1, width, width + 1] {
                rank += 1
                let filler = "/" + String(repeating: "p", count: workspaceBudget - slack - 1)
                try plantRecord(rank, task: "boundary case", workspacePath: filler + token.source)
                let fits = slack >= width
                cases.append((rank, "\(token.name) with \(slack) bytes of room",
                              fits ? filler + token.rendered : filler, !fits))
            }
        }

        let rows = try listedRows()
        for expectation in cases {
            let planted = try row(expectation.rank, in: rows)
            let rendered = try content(of: planted, "workspace")
            #expect(byteIdentical(rendered, expectation.expected),
                    """
                        \(expectation.name): got \(rendered.utf8.count) bytes ending \
                        \(String(rendered.suffix(12)).debugDescription), expected \
                        \(expectation.expected.utf8.count) ending \
                        \(String(expectation.expected.suffix(12)).debugDescription)
                        """)
            #expect(rendered.utf8.count <= workspaceBudget,
                    "\(expectation.name): the content exceeded its budget")
            #expect(field(of: planted, "workspace-truncated")
                == (expectation.truncated ? "true" : "false"),
                    "\(expectation.name): the flag disagrees with the omission")
            #expect(decodedCanonically(rendered) != nil,
                    "\(expectation.name): the output ends in a partial token: \(String(rendered.suffix(12)).debugDescription)")
        }
    }

    @Test func `bounds escape inflation to whole tokens exactly`() throws {
        // Fits raw — exactly the preview bound — and inflates sixfold
        // escaped. The bound applies to the ESCAPED text: whole six-byte
        // tokens, as many as fit, and not one partial byte more.
        let budget = Listing.Bound.taskPreviewBytes
        try plantRecord(1, task: String(repeating: "\u{1B}", count: budget))

        let planted = try row(1, in: try listedRows())
        let rendered = try content(of: planted, "task")

        #expect(rendered == String(repeating: #"\u{1B}"#, count: budget / 6),
                "\(budget / 6) whole tokens and nothing else: \(rendered.utf8.count) bytes")
        #expect(field(of: planted, "task-bytes") == "\(budget)",
                "task-bytes reports the RAW length")
        #expect(field(of: planted, "task-truncated") == "true",
                "not every raw scalar is represented, so the flag is true")
    }

    @Test func `keeps every field budget above the largest token`() {
        // The checked floor: the largest token is the ten-byte `\u{10FFFF}`,
        // and a budget under one token would truthfully emit an empty preview
        // — a bound honoured and a purpose defeated.
        #expect(Listing.Bound.taskPreviewBytes >= 10)
        #expect(Listing.Bound.workspacePathBytes >= 10)
        #expect(Listing.Bound.backendBytes >= 10)
        #expect(Listing.Bound.detailBytes >= 10)
    }

    @Test func `bounds a combining flood by scalars not graphemes`() throws {
        // One grapheme, ten thousand and one scalars: a Character-boundary
        // walk hangs or overflows here; a scalar-token walk cuts between
        // scalars at the budget.
        let flood = "a" + String(repeating: "\u{301}", count: 10_000)
        try plantRecord(1, task: flood)

        let planted = try row(1, in: try listedRows())
        let rendered = try content(of: planted, "task")

        let marksThatFit = (Listing.Bound.taskPreviewBytes - 1) / 2
        #expect(byteIdentical(rendered, "a\(String(repeating: "\u{301}", count: marksThatFit))"),
                "greedy whole-scalar fill up to the budget: \(rendered.utf8.count) bytes")
        #expect(field(of: planted, "task-truncated") == "true")
        #expect(field(of: planted, "task-bytes") == "\(flood.utf8.count)")
    }

    // MARK: Injectivity on adversarial strings

    @Test func `decodes every adversarial rendering back to its one source`() throws {
        let sources = [
            "\u{1B}",                      // a real ESC
            #"\u{1B}"#,                    // the literal six characters
            #"\\u{1B}"#,                   // a backslash before them
            #"\\"#,                        // two source backslashes
            "{braces}{}",
            #"\u{"#,                       // an unterminated lookalike
            #"u{1B}"#,                     // no backslash at all
            "\u{1B}\u{1B}\u{202E}\u{200B}",// adjacent escapes
            // Spellings that are NOT the grammar: a literal \x1B, a REAL ESC
            // (spelt as an escape because Swift forbids the raw byte in
            // source), and a lowercase literal \u{1b}.
            "\\x1B \u{1B} \\u{1b}",        // spellings that are NOT the grammar
        ]
        for (index, source) in sources.enumerated() {
            try plantRecord(index + 1, task: source)
        }

        let rows = try listedRows()
        var renderings: [String] = []
        for (index, source) in sources.enumerated() {
            let rendered = try content(of: try row(index + 1, in: rows), "task")
            #expect(byteIdentical(rendered, expectedRendering(source)),
                    "\(source.debugDescription) rendered as \(rendered.debugDescription)")
            #expect(byteIdentical(decodedCanonically(rendered), source),
                    "\(source.debugDescription) does not round-trip")
            renderings.append(rendered)
        }
        #expect(Set(renderings).count == renderings.count,
                "two sources share a rendering — the grammar is not injective")
    }

    // MARK: What stays exempt, and why it can

    @Test func `closes damage details to printable ascii`() throws {
        // The detail is trusted because it is CLOSED — fixed ASCII fragments
        // and canonical bounded integers — so it needs neither escaping nor a
        // frame. This is the fixture that holds that closure: hostile bytes in
        // the record must never surface in a detail.
        let hostile = "\u{1B}[2J\u{202E}עברית" + String(repeating: "X", count: 4096)
        let undecodable = identifier(1)
        let stored: [String: Any] = [
            "version": 3, "id": undecodable, "backend": "escape_unit",
            "task": "a task", "state": hostile, "generation": 1,
            "containment": "unchecked", "sawEOF": "unknown", "settlement": "complete",
        ]
        let directory = root.appendingPathComponent(undecodable)
        try FileManager.default.createDirectory(at: directory,
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONSerialization.data(withJSONObject: stored)
            .write(to: directory.appendingPathComponent("record.json"))

        // Reserved, never installed.
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent(identifier(2)),
            withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Present, readable by nobody.
        try plantRecord(3, task: "a task nobody may open")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o000],
            ofItemAtPath: root.appendingPathComponent(identifier(3))
                .appendingPathComponent("record.json").path)
        // Valid JSON, too large to project — the detail that interpolates
        // integers, which must stay canonical decimal and nothing else.
        let oversized = root.appendingPathComponent(identifier(4))
        try FileManager.default.createDirectory(at: oversized,
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try Data(repeating: 0x48, count: 17 * 1024 * 1024)
            .write(to: oversized.appendingPathComponent("record.json"))

        let rows = try listedRows()
        let expectations: [(rank: Int, code: String)] = [
            (1, "undecodable"), (2, "initialising"), (3, "unreadable"), (4, "unreadable"),
        ]
        for expectation in expectations {
            let damaged = try row(expectation.rank, in: rows)
            #expect(field(of: damaged, "error") == expectation.code,
                    "rank \(expectation.rank): \(damaged.rendered)")
            let detail = try #require(field(of: damaged, "detail"),
                                      "a tagged row with no detail: \(damaged.rendered)")
            #expect(!detail.isEmpty)
            #expect(detail.utf8.count <= Listing.Bound.detailBytes)
            #expect(detail.unicodeScalars.allSatisfy { (0x20...0x7E).contains($0.value) },
                    """
                        rank \(expectation.rank): a damage detail carried something \
                        outside printable ASCII — the closed-constructor guarantee is \
                        broken: \(detail.debugDescription)
                        """)
            #expect(!detail.contains("XXXX") && !detail.contains("עברית"),
                    "the offending bytes surfaced in the detail: \(detail.prefix(120))")
        }
    }

    @Test func `rejects hostile directory names before they can become rows`() throws {
        try plantRecord(1, task: "the one real dispatch")
        // Names APFS will happily hold and an identifier can never be:
        // a bidi override, an embedded newline, a lookalike in fullwidth
        // digits, and a 38-byte shape that is not a UUID.
        for name in ["d_\u{202E}fedcba98-0000-4000-8000-000000000000",
                     "d_evil\nname",
                     "d_ffffffff-0000-4000-8000-00000000000\u{FF10}",
                     "d_zzzzzzzz-zzzz-zzzz-zzzz-zzzzzzzzzzzz"] {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(name),
                withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }

        let rows = try listedRows()

        #expect(rows.map(\.id) == [identifier(1)],
                "a hostile directory name became a row: \(rows.map(\.id))")
        let page = rows.map(\.rendered).joined(separator: "\n\n")
        #expect(!page.unicodeScalars.contains {
            $0.value < 0x20 && $0 != "\u{A}" || $0 == "\u{202E}"
        }, "a raw hostile scalar from a directory name reached the page")
    }

    @Test func `mints cursors from a closed alphabet needing no escape`() throws {
        try plantRecord(1, task: "first")
        try plantRecord(2, task: "second")
        let listing = Listing(records: try FileSystemDispatchRecords(root: root))

        let cursor = try #require(try listing.page(maxRows: 1).nextCursor,
                                  "two records, one row asked for, no continuation")

        let alphabet = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        #expect(cursor.allSatisfy { alphabet.contains($0) },
                "the cursor left canonical unpadded base64url: \(cursor.debugDescription)")
        #expect(!cursor.contains("="), "padding in an unpadded token")
        #expect(!cursor.unicodeScalars.contains { requiresEscape($0) },
                "a cursor scalar would need the untrusted renderer — the exemption is void")
        // The hard maximum: version, resolved root identity, one 38-byte
        // identifier, two separators, base64-inflated.
        let resolvedRoot = root.standardizedFileURL.resolvingSymlinksInPath().path
        let longestSource = "cw-list-1\n\(resolvedRoot)\n".utf8.count + 38
        #expect(cursor.utf8.count <= 4 * ((longestSource + 2) / 3),
                "the cursor outgrew its own construction: \(cursor.utf8.count) bytes")

        // And what is NOT ours is refused by name, never rendered.
        for hostile in ["not base64 at all!", "abc=", "ab cd", "++//",
                        String(repeating: "A", count: 5000)] {
            #expect(throws: Listing.Refused.self,
                    "\(hostile.debugDescription) was answered rather than refused") {
                _ = try listing.page(after: hostile)
            }
        }
    }

    // MARK: The ceiling, measured where it is real

    /// Every row variant at its maximum, measured AFTER the MCP text encoding
    /// that actually carries it — JSON string quoting, doubled backslashes and
    /// all — against the page budget. One valid row over the budget is the
    /// return/skip/stall/fault dead end reopened.
    @Test func `fits every maximum row variant inside the page budget on the encoded wire`()
        throws
    {
        // Success, every untrusted field at maximum escape expansion, longest
        // vocabulary words a record can carry, a huge generation.
        try plantRecord(1, task: String(repeating: "\u{1B}", count: 4096),
                        backend: String(repeating: "\\", count: 4096),
                        workspacePath: "/" + String(repeating: "\u{1B}", count: 1022),
                        state: "needs_input", verdictState: "needs_input",
                        verdictStrength: "declared",
                        settlement: "persistence_uncertain", generation: Int.max)
        // The damage variants, including the integer-bearing oversized detail.
        let undecodableDirectory = root.appendingPathComponent(identifier(2))
        try FileManager.default.createDirectory(at: undecodableDirectory,
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try Data("not json".utf8)
            .write(to: undecodableDirectory.appendingPathComponent("record.json"))
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent(identifier(3)),
            withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let oversized = root.appendingPathComponent(identifier(4))
        try FileManager.default.createDirectory(at: oversized,
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try Data(repeating: 0x48, count: 17 * 1024 * 1024)
            .write(to: oversized.appendingPathComponent("record.json"))

        let rows = try listedRows()
        #expect(rows.count == 4, "\(rows.map(\.id))")

        // The maximum success row must be maximal THROUGH the new grammar —
        // displayed, framed and escaped — or this ceiling measures the wrong
        // renderer.
        let maximum = try row(1, in: rows)
        #expect(try framedValue(of: maximum, "task").utf8.count
            > Listing.Bound.taskPreviewBytes - 12,
                "the fixture did not fill the preview budget; the ceiling is untested")

        for planted in rows {
            // The REAL encoding step: the row's text as it sits inside the
            // MCP JSON reply, quoting and escape-doubling included.
            let encoded = try JSONSerialization.data(withJSONObject: ["text": planted.rendered])
            let wireBytes = encoded.count - #"{"text":""}"#.utf8.count
            #expect(wireBytes <= Listing.Bound.pageBytes,
                    """
                        one \(planted.id) row is \(wireBytes) bytes on the encoded wire \
                        against a \(Listing.Bound.pageBytes)-byte page budget — the \
                        dead end is back through the encoding
                        """)
        }
    }

    @Test func `returns a maximum row wherever it falls and keeps paging past it`() throws {
        for rank in [1, 5, 9] {
            try plantRecord(rank, task: String(repeating: "\u{1B}", count: 4096),
                            backend: String(repeating: "\\", count: 4096),
                            workspacePath: "/\(String(repeating: "\u{1B}", count: 1022))")
        }
        for rank in [2, 4, 6, 8, 10] {
            try plantRecord(rank, task: "an ordinary neighbour")
        }
        let listing = Listing(records: try FileSystemDispatchRecords(root: root))

        var returned: [String] = []
        var cursor: String?
        for _ in 0..<40 {
            let page = try listing.page(after: cursor, maxRows: 2)
            let spent = page.rows.map { $0.rendered.utf8.count + 2 }.reduce(0, +)
            #expect(spent <= Listing.Bound.pageBytes,
                    "a page spent \(spent) bytes against \(Listing.Bound.pageBytes)")
            returned += page.rows.map(\.id)
            guard let next = page.nextCursor else { break }
            cursor = next
        }

        #expect(returned == [1, 2, 4, 5, 6, 8, 9, 10].map(identifier),
                """
                    every row in order, each exactly once, maximum rows included — \
                    first, middle and last: \(returned)
                    """)

        // And the maximum rows really did travel through the new renderer:
        // displayed, framed, escaped — or this proved paging over the wrong
        // row shape.
        let pageOnceMore = try listing.page(maxRows: 10)
        for rank in [1, 5, 9] {
            let maximum = try #require(pageOnceMore.rows.first { $0.id == identifier(rank) })
            let framed = try framedValue(of: maximum, "task")
            #expect(framed.contains(#"\u{1B}"#) && !framed.contains("\u{1B}"),
                    "the maximum row at rank \(rank) is not the escaped shape: \(String(framed.prefix(24)).debugDescription)")
        }
    }
}
