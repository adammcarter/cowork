//: @use-case:capabilities.every_row_string_is_rendered_and_bounded
import Foundation
import Testing

/// The journey for `capabilities.every_row_string_is_rendered_and_bounded`.
///
/// An executable path, a rejection reason, a backend name and an endpoint URL
/// are all strings somebody put in a file — and the escaping slice's reasoning
/// carries exactly as it did for a task preview, because the question was never
/// who WROTE the string. It is who READS it: an orchestrating model and a
/// terminal, neither of which can tell a row cowork rendered from a row a
/// configured value drew.
///
/// So every configured string in a capability row goes through the shipped
/// `RenderedField` — escaped per Unicode scalar, bounded in whole tokens,
/// wrapped in one renderer-owned FSI…PDI frame — and travels under a
/// `-display` key, never as an operational value. Nothing new is written for
/// this tool: a second renderer is a second escape grammar, and two of those is
/// how a character slips between them.
@Suite
struct ACapabilityRowIsRenderedAndBoundedJourney {
    private let stage: JourneyStage

    /// A path that reorders the line it is drawn on, and one that would let a
    /// configured value write what looks like an escape.
    private let hostileName = "agent\u{202E}back\\slash"

    init() throws {
        stage = try JourneyStage()
    }

    private func hostileExecutable() throws -> String {
        let file = URL(fileURLWithPath: stage.path(hostileName))
        try "#!/bin/sh\nprintf 'CAPABILITY JOURNEY: never started by a look\\n'\n"
            .write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: file.path)
        return file.path
    }

    /// The same path as TOML writes it: the one backslash doubled, which is the
    /// file's own escaping and not the row's.
    private func asTOML(_ path: String) -> String {
        path.replacingOccurrences(of: "\\", with: "\\\\")
    }

    /// A path no filesystem produced, so the only thing that can bound it is
    /// the row.
    private var oversizedPath: String { "/" + String(repeating: "z", count: 4000) }

    private func configured() throws -> [String: String] {
        try stage.configured("""
        [cli.hostile]
        executable = "\(asTOML(try hostileExecutable()))"
        args = ["{task}"]
        task_delivery = "argv"

        [cli.oversized]
        executable = "\(oversizedPath)"
        args = ["{task}"]
        task_delivery = "argv"

        [cli."שלום"]
        executable = "/bin/sh"
        args = ["-c", "true", "{task}"]
        task_delivery = "argv"
        """)
    }

    @Test func `renders a configured path as visible escapes inside one frame`() throws {
        let answer = try capabilityAnswer(from: try configured())

        let row = try #require(answer.row("hostile"), "\(answer.raw)")
        let framed = try #require(row["launch-path-display"])
        #expect(framed.hasPrefix(firstStrongIsolate) && framed.hasSuffix(popDirectionalIsolate),
                """
                    the renderer's own frame is what stops a strong-RTL run reordering the \
                    line around it
                    """)

        let content = try #require(row.display("launch-path"))
        #expect(content.contains(canonicalEscape("\u{202E}")),
                "the override arrived able to act: \(content.debugDescription)")
        #expect(content.contains(#"\\"#),
                "a backslash renders as two, or a configured value could WRITE an escape")
        #expect(!content.contains("\u{202E}"),
                "an unescaped override in a rendered field is the whole defect")
    }

    @Test func `frames a backend name that could otherwise reorder its own row`() throws {
        let answer = try capabilityAnswer(from: try configured())

        let row = try #require(answer.rows.first { $0.backend == "שלום" }, "\(answer.raw)")
        let framed = try #require(row["backend-display"])
        #expect(framed.hasPrefix(firstStrongIsolate) && framed.hasSuffix(popDirectionalIsolate))
        #expect(byteIdentical(row.display("backend"), "שלום"),
                """
                    ordinary Hebrew is not escaped — escaping real text would make the tool \
                    worse than the attack
                    """)
    }

    @Test func `bounds a path no filesystem could have produced`() throws {
        let answer = try capabilityAnswer(from: try configured())

        let row = try #require(answer.row("oversized"), "\(answer.raw)")
        let content = try #require(row.display("launch-path"))
        #expect(content.utf8.count <= 1024,
                """
                    a row is frozen with a maximum, so a page budget in front of it is a \
                    budget: \(content.utf8.count) bytes
                    """)
        #expect(row["launch-path-truncated"] == "true",
                """
                    and it says so, because a value cut without saying is a value a caller \
                    would copy back
                    """)
    }

    @Test func `keeps every encoded row under the row ceiling`() throws {
        // Forty rows, each naming a maximum-length path: the answer a bound has
        // to survive rather than the answer a fixture usually produces. The
        // claim is the one `list` pays for too — a ROW is frozen with a
        // maximum, which is what makes any budget in front of it a budget
        // rather than a hope.
        var file = ""
        for index in 0..<40 {
            file += """
            [cli.row\(String(format: "%02d", index))]
            executable = "\(oversizedPath)"
            args = ["{task}"]
            task_delivery = "argv"

            """
        }
        let answer = try capabilityAnswer(from: try stage.configured(file))

        #expect(!answer.isError, "\(answer.raw.prefix(400))")
        #expect(answer.rows.count == 40, "every configured backend is answered for")
        for block in answer.raw.components(separatedBy: "\n\n") {
            #expect(block.utf8.count <= 4096,
                    "one encoded row is \(block.utf8.count) bytes; nothing here is unbounded")
        }
    }
}
//: @use-case:end capabilities.every_row_string_is_rendered_and_bounded
