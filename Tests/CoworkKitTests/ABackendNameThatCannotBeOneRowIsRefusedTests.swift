@testable import CoworkKit
import Foundation
import Testing

/// A backend name that cannot be rendered as one operational row is not a
/// name. It is refused at load.
///
/// Measured against the shipped binary: `capabilities` renders one
/// `key: value` per line. A `[provider."evil\nbackend-id: omlx\ntransport: cli"]`
/// row loaded, and the operational `backend-id` line — raw on purpose, because
/// callers feed it back into `dispatch` — forged:
///
/// ```
///   backend-display: ⁨evil\u{A}backend-id: omlx\u{A}transport: cli⁩
///   backend-id: evil
///   backend-id: omlx        ← FORGED
///   transport: cli          ← FORGED
///   transport: endpoint
/// ```
///
/// The `-display` field is already defended. Escaping `backend-id` is NOT
/// the fix: the tool contract says operational values are never escaped.
/// The only correct gate is refusal at load. `[cli."evil\nbackend-id: forged"]`
/// forges identically, so the gate covers both table kinds.
///
/// The predicate is `HostileScalars.requiresEscape`, used wholesale — the
/// escape profile in one place, because two of them is how a character slips
/// between them. That includes a bare backslash, which still renders as one
/// row; the over-strictness is deliberate (see the arm).
///
/// ```
///   THE FUNNEL   the first statement of both name loops in
///                Configuration.read(_:) — before any interpolation of the
///                raw name into a refusal (`wrongType` and
///                `provider.\(name)` both do)
///   THE MOMENT   LOAD. A name that has already been admitted is a name
///                that will be printed raw
///   THE SHAPE    a refusal whose own message cannot forge a line: the
///                payload is `HostileScalars.escaping(name)`, never the
///                raw name
/// ```
///
/// BUILDER: add `Configuration.Invalid.backendNameCannotBeOneRow(table:name:)`
/// where `table` is `"cli"` or `"provider"` (never interpolated with the
/// name) and `name` is already `HostileScalars.escaping(...)`. Throw it as
/// the first statement of both name loops. These tests do not mention the
/// case so they compile today.
@Suite
struct ABackendNameThatCannotBeOneRowIsRefusedTests {

    /// Both tables the measured exploit lands in. Parameterised so a gate
    /// that closed only `[provider.*]` stays red on `[cli.*]`.
    static let tableKinds = ["provider", "cli"]

    /// The refusal, or `nil` where the file loaded. Typed throws means the
    /// `catch` binds a `Configuration.Invalid` and nothing else can arrive here.
    private func refusal(loading text: String) -> Configuration.Invalid? {
        do {
            _ = try Configuration.read(source: text)
            return nil
        } catch {
            return error
        }
    }

    private func refusal(loading document: [String: CoworkTOML.Value]) -> Configuration.Invalid? {
        do {
            _ = try Configuration.read(document)
            return nil
        } catch {
            return error
        }
    }

    private func read(_ document: [String: CoworkTOML.Value]) throws -> Configuration {
        try Configuration.read(document)
    }

    /// One complete, otherwise-valid row under `kind`, so a refusal can only
    /// have come from the name. Built as a document rather than TOML source:
    /// the rule lives after parse, and a scalar TOML might reject (NUL) would
    /// otherwise paint a green refusal that never reached the gate.
    private func oneRow(kind: String, name: String) -> [String: CoworkTOML.Value] {
        switch kind {
        case "provider":
            return [
                "provider": .table([
                    // `kind` is REQUIRED on a provider row (ADR 008 clause 8),
                    // so a fixture that omits it is refused for a reason that
                    // has nothing to do with the NAME this suite is about.
                    name: .table(["base_url": .string("http://127.0.0.1:8062"),
                                  "kind": .string("openai_compatible")]),
                ]),
            ]
        case "cli":
            return [
                "cli": .table([
                    name: .table([
                        "executable": .string("/bin/sh"),
                        "args": .array([.string("{task}")]),
                        "task_delivery": .string("argv"),
                    ]),
                ]),
            ]
        default:
            fatalError("unknown table kind \(kind)")
        }
    }

    // MARK: 1 · A name that cannot be one row

    /// Each of these makes `HostileScalars.requiresEscape` true for at least
    /// one scalar. The first is the measured exploit; the rest are the same
    /// hole under a different scalar.
    static let namesThatCannotBeOneRow = [
        // The measured exploit: LF forges a second `backend-id:` line.
        "evil\nbackend-id: omlx",
        // CR — a different line ending, the same forge.
        "evil\rbackend-id: x",
        // Unicode line/paragraph separators. A reader that only looked for
        // `\n` / `\r` would let these through; they still break a line.
        "evil\u{2028}x",
        "evil\u{2029}x",
        "evil\u{0}x",
        // Format characters: LRM, and RLO (the bidi override).
        "evil\u{200E}x",
        "evil\u{202E}x",
        // Default-ignorable (BOM / ZWNBSP).
        "evil\u{FEFF}x",
        // Deliberately over-strict. `requiresEscape` is true for a bare
        // backslash. I am using the profile WHOLESALE rather than forking
        // it: a backslash still renders as one row, so this arm is
        // stricter than "cannot be one row". Nobody names a backend with
        // a backslash and the shipped config is plain ASCII, so the cost
        // is zero and the fork risk is not.
        "back\\slash",
    ]

    @Test(arguments: tableKinds, namesThatCannotBeOneRow)
    func `refuses a name that cannot be one row`(kind: String, name: String) {
        #expect(refusal(loading: oneRow(kind: kind, name: name)) != nil, """
        `[\(kind).…]` loaded a name that HostileScalars would escape. \
        `backend-id` is printed raw, so the only correct gate is refusal \
        at load — and it has to fire for both table kinds.
        """)
    }

    /// The measured spelling, through the TOML reader. The document-based
    /// arms above pin the gate; this arm pins that the real file the user
    /// wrote actually reaches it.
    @Test func `the measured TOML spelling is refused at load`() throws {
        let text = #"""
        [provider."evil\nbackend-id: omlx"]
        base_url = "http://127.0.0.1:8062"
        kind = "openai_compatible"
        """#

        // The premise, and it is the half that would otherwise fail silently:
        // a TOML reader that stopped decoding `\n` would make this fixture a
        // harmless one-line name, and the test would go green having proved
        // nothing about a newline it never carried.
        let document = try CoworkTOML.read(text)
        let names = document["provider"]?.table.map { Array($0.keys) } ?? []
        try #require(names.contains(where: { $0.contains("\n") }), """
        TOML no longer decodes \\n in a quoted key, so this is not the \
        measured path: \(names)
        """)

        #expect(refusal(loading: text) != nil, """
        the measured `[provider."evil\\nbackend-id: omlx"]` spelling loaded. \
        That is the file that forged a second backend-id line.
        """)
    }

    // MARK: 2 · The false positives — equal weight, and the expensive direction

    /// Every real shipped name. A gate that refused any of these takes
    /// working configuration away from everybody.
    static let shippedNames = [
        "claude", "codex", "codex-deep", "codex-run", "cursor",
        "grok", "opencode", "nvidia", "omlx-local", "qwen-payg", "qwen-sub",
    ]

    @Test(arguments: tableKinds, shippedNames)
    func `still loads an ordinary shipped name`(kind: String, name: String) throws {
        let file = try read(oneRow(kind: kind, name: name))

        let admitted = kind == "provider"
            ? file.providers[name] != nil
            : (file.backends[name] != nil || file.unrunnableBackends[name] != nil)
        #expect(admitted, """
        `[\(kind).\(name)]` was refused or dropped. It is a real shipped \
        name, and the refusal must cost nobody a working row.
        """)
    }

    /// Ordinary letters outside ASCII. HostileScalars' own doc says escaping
    /// ordinary text "would make every non-ASCII task unreadable and the
    /// tool worse than the attack". A name gate that refuses these is a
    /// false positive of that exact kind.
    static let ordinaryNonASCIINames = ["café", "модель"]

    @Test(arguments: tableKinds, ordinaryNonASCIINames)
    func `still loads an ordinary non-ASCII name`(kind: String, name: String) throws {
        let file = try read(oneRow(kind: kind, name: name))

        let admitted = kind == "provider"
            ? file.providers[name] != nil
            : (file.backends[name] != nil || file.unrunnableBackends[name] != nil)
        #expect(admitted, """
        `[\(kind).\(name)]` was refused. It is ordinary letters, and a name \
        gate that refuses those is a false positive.
        """)
    }

    // MARK: 3 · The refusal's own message must not forge a line

    @Test(arguments: tableKinds)
    func `the refusal's own message does not forge a line`(kind: String) throws {
        let refused = try #require(
            refusal(loading: oneRow(kind: kind, name: "evil\nbackend-id: omlx")),
            "nothing was refused at all"
        )

        // Assert on these four specifically — do NOT assert "no scalar
        // requiring escape", because the escaped form legitimately contains
        // a backslash and that assertion would contradict itself.
        //
        // `!contains("\n")` alone is not enough. Swift's synthesized
        // `String(describing:)` already escapes associated strings, so a
        // payload that still holds the raw name dumps as the two characters
        // `\` `n` and this would stay green. The escaped token `\u{A}` is
        // what forces `HostileScalars.escaping` into the payload.
        let message = String(describing: refused)
        #expect(!message.contains("\n"), """
        the refusal forges a line with LF: \(message.debugDescription)
        """)
        #expect(!message.contains("\r"), """
        the refusal forges a line with CR: \(message.debugDescription)
        """)
        #expect(!message.contains("\u{2028}"), """
        the refusal forges a line with U+2028: \(message.debugDescription)
        """)
        #expect(!message.contains("\u{2029}"), """
        the refusal forges a line with U+2029: \(message.debugDescription)
        """)
        #expect(message.contains("\\u{A}"), """
        the refusal does not carry the escaped name: \(message.debugDescription). \
        A synthesized dump of the raw name is already line-safe and would hide \
        the forge; the payload has to be HostileScalars.escaping(name).
        """)
    }

    /// Forces the check to be FIRST in the loop. A non-table value today
    /// throws `wrongType(table:kind, key: rawName)`. `String(describing:)`
    /// of that case is already line-safe, so "no raw newline" would pass
    /// without the name gate existing. The observable is that wrongType
    /// must not be the refusal that fires.
    @Test(arguments: tableKinds)
    func `a hostile name is refused before another refusal can quote it`(kind: String) throws {
        let document: [String: CoworkTOML.Value] = [
            kind: .table(["evil\nbackend-id: omlx": .string("not-a-table")]),
        ]
        let refused = try #require(
            refusal(loading: document),
            "nothing was refused at all"
        )

        if case .wrongType = refused {
            Issue.record("""
            wrongType fired for a hostile name. The name check must be the \
            first statement of the loop, before the table guard interpolates \
            the raw key.
            """)
        }

        let message = String(describing: refused)
        #expect(!message.contains("\n"), """
        a later refusal quoted the raw name and forged a line: \
        \(message.debugDescription)
        """)
        #expect(message.contains("\\u{A}"), """
        the refusal does not carry the escaped name: \(message.debugDescription)
        """)
    }

    @Test func `a hostile name refuses the whole file rather than being left out of it`() {
        let document: [String: CoworkTOML.Value] = [
            "provider": .table([
                "good": .table(["base_url": .string("http://127.0.0.1:8062")]),
                "evil\nbackend-id: omlx": .table([
                    "base_url": .string("http://127.0.0.1:8062"),
                ]),
            ]),
        ]
        #expect(refusal(loading: document) != nil, """
        a file holding one hostile provider name loaded. The good row \
        serving anyway is the worst outcome available: the user sees \
        cowork working and never learns a name will forge a line.
        """)
    }
}
