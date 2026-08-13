//: @use-case:dispatch.configuration.nothing_in_the_file_is_quietly_passed_over
@testable import CoworkKit
import Foundation
import Testing

/// **A key the FORMAT has and this build has not grown is accepted and
/// reported. It is never confused with a misspelling** — which is the whole of
/// the closed schema's third clause, and the difference is the whole file.
///
/// ```
///   idle_seconds = 300      real key, unbuilt  -> row runs, key reported
///   idle_secnods = 300      misspelling        -> the file stops, by name
/// ```
///
/// Moving a key from the first category to the second does not degrade
/// gracefully: a `[cli.*]` key the reader does not recognise throws
/// `unknownKey`, and `Configuration.read` throws for the WHOLE DOCUMENT. A user
/// who wrote one real key of the format loses every backend they configured.
///
/// `ConfigurationTests` could not see that. It pins the unimplemented list of
/// `examples/config.toml` exactly, and that file declares `idle_seconds` in no
/// row — it appears only in a comment — so the key is in the not-yet-built set
/// and in no fixture. Its strictness tests all supply keys that are MEANT to be
/// refused, so a real key wrongly moved into the refused category is invisible
/// to every one of them. Measured: removing `idle_seconds` from the list left
/// that suite green.
///
/// The keys below are the FORMAT's, taken from the legacy file this reader was
/// written against — not from the reader's own source, which is the thing under
/// test.
@Suite
struct AKeyTheFormatHasIsReportedNotRefusedTests {

    /// A key the format has and this build does not act on, spelled with a
    /// value of the shape the legacy file gives it.
    struct Unbuilt: CustomStringConvertible, Sendable {
        let key: String
        let value: String
        var description: String { "\(key) = \(value)" }
    }

    /// Every one of them. `examples/config.toml` declares four of these in real
    /// rows and mentions the fifth — `idle_seconds`, the deadline that catches
    /// a stopped one-shot — only in prose, which is exactly why nothing noticed
    /// when it stopped being accepted.
    static let unbuilt: [Unbuilt] = [
        Unbuilt(key: "declare_args", value: #"["--mcp-config", "{declare_config}"]"#),
        Unbuilt(key: "prepend_exe_dir_to_path", value: "true"),
        Unbuilt(key: "output_field", value: #""text""#),
        Unbuilt(key: "stop_reason_field", value: #""stopReason""#),
        Unbuilt(key: "idle_seconds", value: "300"),
    ]

    /// An ordinary row, plus whatever lines this arm wants inside it.
    private func row(_ name: String, declaring lines: [String] = []) -> String {
        ([
            "[cli.\(name)]",
            #"executable = "/bin/sh""#,
            #"args = ["{task}"]"#,
            #"task_delivery = "argv""#,
        ] + lines).joined(separator: "\n")
    }

    // MARK: Accepted, and said out loud

    @Test(arguments: unbuilt)
    func `a key the format has and this build has not grown is reported, never refused`(
        _ unbuilt: Unbuilt
    ) throws {
        let file: Configuration
        do {
            file = try Configuration.read(source: row("agent", declaring: [unbuilt.description]))
        } catch {
            Issue.record("""
                a real key of the format was refused as a misspelling, so the user who wrote \
                `\(unbuilt.key)` lost every backend in their file over it: \(error)
                """)
            return
        }

        #expect(file.backends["agent"]?.executable == "/bin/sh", """
            the row carrying `\(unbuilt.key)` did not survive the read, so the key cost the user \
            the backend rather than merely being unbuilt: \(file.unrunnableBackends)
            """)
        #expect(file.unimplemented.contains(.key(table: "cli.agent", named: unbuilt.key)), """
            `\(unbuilt.key)` was accepted and then passed over in silence, which is the third \
            category clause 3 refuses to have: a key the user wrote and cowork ignored looks \
            exactly like one that worked. Reported: \(file.unimplemented)
            """)
    }

    @Test func `a row may carry every unbuilt key at once and still run`() throws {
        // The keys are in one set, so a build that lost the set entirely fails
        // every arm above for one reason. This is the shape a real row has:
        // several of them together, beside the keys that are acted on.
        let file = try Configuration.read(
            source: row("agent", declaring: Self.unbuilt.map(\.description)))

        #expect(file.backends["agent"]?.executable == "/bin/sh")
        #expect(file.unimplemented.sorted() == Self.unbuilt
            .map { Configuration.Unimplemented.key(table: "cli.agent", named: $0.key) }
            .sorted(), """
            the row did not report exactly the keys it declared and this build does not act on: \
            \(file.unimplemented)
            """)
    }

    @Test(arguments: unbuilt)
    func `a real key never costs the user the backends that have nothing to do with it`(
        _ unbuilt: Unbuilt
    ) throws {
        // The consequence that makes the distinction worth having, and the one
        // an arm reading a single row cannot see. `Configuration.read` throws
        // for the whole DOCUMENT, so a key wrongly filed as a misspelling does
        // not spoil its own row — it takes every other row with it.
        let file: Configuration
        do {
            file = try Configuration.read(source: [
                row("declarer", declaring: [unbuilt.description]),
                row("bystander"),
            ].joined(separator: "\n\n"))
        } catch {
            Issue.record("""
                `\(unbuilt.key)` in one row refused the whole file, so `bystander` — which never \
                mentions it — stopped working too: \(error)
                """)
            return
        }

        #expect(file.backends.keys.sorted() == ["bystander", "declarer"], """
            a file where one row declares `\(unbuilt.key)` lost a backend: \(file.backends.keys)
            """)
    }

    // MARK: And a misspelling still stops the file

    /// A misspelling of each real key, one edit away from it. Kept beside the
    /// arms above deliberately: accepting a real key must not be achieved by
    /// accepting anything that looks vaguely like one, and a set that only ever
    /// proved acceptance would be satisfied by a schema that is not closed at
    /// all.
    static let misspellings = ["declare_arg", "declare_argss", "prepend_exe_dir_to_pat",
                               "output_fields", "stop_reason_feild", "idle_secnods",
                               "idle_second", "idel_seconds"]

    @Test(arguments: misspellings)
    func `a misspelling of one of them still stops the file where it was written`(key: String) {
        #expect(throws: Configuration.Invalid.unknownKey(table: "cli.agent", key: key)) {
            try Configuration.read(source: self.row("agent", declaring: ["\(key) = 300"]))
        }
    }
}
//: @use-case:end dispatch.configuration.nothing_in_the_file_is_quietly_passed_over
