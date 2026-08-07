//: @use-case:dispatch.standing.a_standing_flag_list_that_never_names_the_file_is_refused_at_load
@testable import CoworkKit
import Foundation
import Testing

/// `standing_args` must contain `{standing_file}`, and the file is where that is
/// decided.
///
/// **Round 4 found the gap.** A row declaring `standing_args =
/// ["--some-unrelated-flag"]` satisfies "both keys present" perfectly well. It
/// would write the carrier, launch the worker, and record
/// `standing.offered=argv` for a path that never entered argv — precisely the
/// false claim this whole slice exists to prevent, arriving through the one
/// door the slice opened.
///
/// ```
///   standing_args = ["--rules", "{standing_file}"]   a mechanism
///   standing_args = ["--rules"]                      a flag naming nothing
///   standing_args = []                               the same, spelt shorter
/// ```
///
/// Refused at LOAD, like every other malformed row: the person who wrote the
/// line is the one who sees the refusal, and ADR 005 clause 2 makes a
/// configuration error a reason to refuse service rather than something to
/// discover on the first dispatch.
///
/// **A row naming a FILE and no flag is a different case and is not refused
/// here.** It loads exactly as it does today — `examples/config.toml`'s
/// opencode row is that shape, and it is the specification — and standing prose
/// is refused for it at dispatch as `cli.standing-not-wired`. The design says
/// both things in two places; this is the reading the shipped example forces,
/// and the journeys pin the dispatch-time half.
@Suite
struct AStandingFlagThatNamesNoFileIsRefusedTests {

    private func read(_ text: String) throws -> Configuration {
        try Configuration.read(try CoworkTOML.read(text))
    }

    private func row(standingArgs: String) -> String {
        """
        [cli.blind]
        executable = "/bin/sh"
        args = ["-c", "work", "{task}"]
        task_delivery = "argv"
        standing_file = "{workspace}/.cowork-standing.md"
        standing_args = \(standingArgs)
        """
    }

    @Test(arguments: [
        #"["--some-unrelated-flag"]"#,
        #"[]"#,
        #"["--rules-file"]"#,
        #"["--rules-file", "{workspace}/.cowork-standing.md"]"#,
        #"["--rules-file", "{standing-file}"]"#,
        #"["--rules-file", "{task}"]"#,
    ])
    func `refuses a standing flag list that never names the file`(standingArgs: String) throws {
        do {
            let file = try read(row(standingArgs: standingArgs))
            Issue.record("""
                `standing_args = \(standingArgs)` was accepted. Nothing in it names the carrier, \
                so this row would write the prose, launch a worker that is never told where it \
                is, and record `standing.offered=argv` for a path that never entered argv. \
                Loaded backends: \(file.backends.keys.sorted())
                """)
        } catch {
            let described = String(describing: error)
            #expect(described.contains("cli.blind"), """
                the refusal does not name the row it is about, so nobody can find the line they \
                have to fix: \(described)
                """)
            #expect(described.lowercased().contains("standing"), """
                and it does not name what was wrong with it: \(described)
                """)
        }
    }

    @Test func `accepts the one shape that is a mechanism, and stops calling it unbuilt`() throws {
        let file = try read(row(standingArgs: #"["--rules-file", "{standing_file}"]"#))

        #expect(file.backends["blind"] != nil, """
            a row declaring both halves of the mechanism is exactly the shape this build now \
            runs, and it did not survive the read: \(file.unrunnableBackends)
            """)
        #expect(!file.unimplemented.contains(.key(table: "cli.blind", named: "standing_args")), """
            `standing_args` is still reported as a key this build has not grown into. A key \
            this build now acts on must stop being reported as unbuilt: \(file.unimplemented)
            """)
        #expect(!file.unimplemented.contains(
            .parsedButNotPerformed(table: "cli.blind", named: "standing_file")), """
            and `standing_file` is still reported as read-and-performed-by-nobody, which was \
            true for exactly as long as nothing wrote the carrier: \(file.unimplemented)
            """)
    }

    @Test func `still reads a row that names a file and no way of pointing at it`() throws {
        // A GUARD rather than a red: this shape loads today and must go on
        // loading. `examples/config.toml`'s opencode row is it, verbatim, and the
        // example is the specification — refusing it at load would take the
        // shipped file with it. The row is not standing-capable, which is a
        // fact `capabilities` states and `dispatch` refuses on, and both of
        // those live in the journeys.
        let file = try read("""
        [cli.opencode]
        executable = "/bin/sh"
        args = ["-c", "work", "{task}"]
        task_delivery = "argv"
        standing_file = "{workspace}/.cowork-standing.md"
        """)

        #expect(file.backends["opencode"] != nil,
                "the shipped shape stopped loading: \(file.unrunnableBackends)")
        #expect(file.unimplemented.contains(
            .parsedButNotPerformed(table: "cli.opencode", named: "standing_file")), """
            with no flag to point at it, this file is still read into the descriptor and acted \
            on by nobody — and saying so is the whole of clause 3: \(file.unimplemented)
            """)
    }
}

//: @use-case:end dispatch.standing.a_standing_flag_list_that_never_names_the_file_is_refused_at_load
