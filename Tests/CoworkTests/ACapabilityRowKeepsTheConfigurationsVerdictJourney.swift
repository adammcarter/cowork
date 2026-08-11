//: @use-case:capabilities.a_row_never_contradicts_the_configuration_that_is_loaded
import Foundation
import Testing

/// The journey for
/// `capabilities.a_row_never_contradicts_the_configuration_that_is_loaded`.
///
/// Two verdicts live in a row and they are not the same verdict:
///
/// ```
///   configuration     the READER's, about the snapshot this server HOLDS.
///                     Already computed — `Configuration.unrunnableBackends`
///                     carries the refusals with their reasons — so it is
///                     reported verbatim and never recomputed. A second
///                     opinion here could contradict the configuration the
///                     running server is actually serving from.
///
///   launch-preflight  the FILESYSTEM's, about the frozen absolute pathname,
///                     at the instant of the look. Snapshot-relative: the file
///                     changing does not change what was admitted, and what was
///                     admitted does not change because a file changed.
/// ```
///
/// Keeping them apart is what stops the two failure modes that look reasonable
/// from the inside: a rejected backend described by a filesystem word — as
/// though a good `stat` could overturn a reader's refusal — and an accepted
/// backend un-accepted mid-session because somebody deleted a file, which would
/// have the row claim an admission decision that never happened.
@Suite
struct ACapabilityRowKeepsTheConfigurationsVerdictJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @discardableResult
    private func executable(_ name: String) throws -> String {
        let file = URL(fileURLWithPath: stage.path(name))
        try "#!/bin/sh\nprintf 'CAPABILITY JOURNEY: never started by a look\\n'\n"
            .write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: file.path)
        return file.path
    }

    private func configured() throws -> [String: String] {
        try stage.configured("""
        [cli.present]
        executable = "\(try executable("present-agent"))"
        args = ["{task}"]
        task_delivery = "argv"

        [cli.absent]
        executable = "\(stage.path("nowhere/agent"))"
        args = ["{task}"]
        task_delivery = "argv"

        [cli.unbuildable]
        executable = "/bin/sh"
        args = ["-c", "true"]
        task_delivery = "stdin_json_stream_user"

        [provider.omlx]
        base_url = "http://127.0.0.1:1"
        kind = "anthropic"
        """)
    }

    /// Two looks in ONE server, with something changed on disk in between —
    /// which is the only way to see a snapshot-relative fact hold still while
    /// the world moves.
    private func lookTwice(changing change: @escaping @Sendable () -> Void) throws
        -> (first: CapabilityAnswer, second: CapabilityAnswer)
    {
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "capabilities", [:]) },
            { _ in change(); return .call(id: 3, "capabilities", [:]) },
        ], environment: try configured())
        return (CapabilityAnswer(replies[2] ?? [:]), CapabilityAnswer(replies[3] ?? [:]))
    }

    // MARK: The reader's verdict, reported and not recomputed

    @Test func `reports the reader's own refusal word for word`() throws {
        let answer = try capabilityAnswer(from: try configured())

        let row = try #require(answer.row("unbuildable"), "\(answer.raw)")
        #expect(row["configuration-admission"] == "rejected")
        #expect(row.display("configuration-rejection") == "task_delivery = stdin_json_stream_user",
                "the reason is the reader's own, carried across unchanged")
    }

    @Test func `performs no preflight on a row the reader refused`() throws {
        // `/bin/sh` is present and executable, so a build that looked anyway
        // would have something flattering to say — which is exactly why it must
        // not look. A backend the configuration rejected is not described by a
        // filesystem word at all.
        let answer = try capabilityAnswer(from: try configured())

        let row = try #require(answer.row("unbuildable"), "\(answer.raw)")
        #expect(row["launch-preflight"] == "not_performed(configuration_rejected)")
        #expect(row["reachability"] == "not_applicable")
        #expect(row["launch-path-display"] == nil,
                "a row with no admitted launch pathname has none to report")
    }

    @Test func `obeys the state matrix on every row it answers`() throws {
        // The whole matrix, over every shape at once. Written as implications
        // rather than as one expected blob, so a build that invents a
        // combination fails on the combination it invented.
        let answer = try capabilityAnswer(from: try configured())
        #expect(!answer.rows.isEmpty, "\(answer.raw)")

        for row in answer.rows {
            let transport = row["transport"] ?? "missing"
            let configuration = row["configuration-admission"] ?? "missing"
            let preflight = row["launch-preflight"] ?? "missing"
            let reachability = row["reachability"] ?? "missing"
            let shape = """
                \(row.backend): \(transport)/\(configuration) -> \
                \(preflight)/\(reachability)
                """

            switch (transport, configuration) {
            case ("cli", "accepted"):
                #expect(preflight == "candidate"
                    || preflight.hasPrefix("unavailable"), "\(shape)")
                #expect(reachability == "not_applicable", "\(shape)")
                // The invariant the whole slice turns on, read off the wire:
                // an admitted CLI backend has a frozen ABSOLUTE pathname, so
                // no later component can reinterpret it against a directory.
                #expect(row.display("launch-path")?.hasPrefix("/") == true,
                        "an accepted CLI row without an absolute launch pathname: \(shape)")
            case ("cli", "rejected"):
                #expect(preflight == "not_performed(configuration_rejected)", "\(shape)")
                #expect(reachability == "not_applicable", "\(shape)")
            case ("endpoint", "accepted"):
                #expect(preflight == "not_applicable", "\(shape)")
                #expect(["reachable", "unreachable", "not_probed"].contains(reachability),
                        "an accepted endpoint used a word outside the closed vocabulary: \(shape)")
            case ("endpoint", "rejected"):
                #expect(preflight == "not_applicable", "\(shape)")
                #expect(reachability == "not_performed(configuration_rejected)", "\(shape)")
            default:
                Issue.record("a row outside the state matrix: \(shape)")
            }
        }
    }

    // MARK: Snapshot-relative, in both directions

    @Test func `an accepted file that disappears is a preflight fact, not a re-admission`()
        throws
    {
        let path = try executable("present-agent")
        let looks = try lookTwice { try? FileManager.default.removeItem(atPath: path) }

        let before = try #require(looks.first.row("present"), "\(looks.first.raw)")
        #expect(before["launch-preflight"] == "candidate")

        let after = try #require(looks.second.row("present"), "\(looks.second.raw)")
        #expect(after["configuration-admission"] == "accepted",
                "the snapshot admitted this row and no file can un-admit it")
        let preflight = try #require(after["launch-preflight"])
        #expect(preflight.hasPrefix("unavailable"), "\(preflight)")
        #expect(preflight.contains("absent"), "\(preflight)")
    }

    @Test func `execute permission removed after load is a preflight fact too`() throws {
        let path = try executable("present-agent")
        let looks = try lookTwice {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644],
                                                   ofItemAtPath: path)
        }

        let after = try #require(looks.second.row("present"), "\(looks.second.raw)")
        #expect(after["configuration-admission"] == "accepted")
        let preflight = try #require(after["launch-preflight"])
        #expect(preflight.hasPrefix("unavailable"), "\(preflight)")
        #expect(preflight.contains("executable"),
                "a file that is there and cannot be executed is its own answer: \(preflight)")
    }

    @Test func `a reload re-evaluates admission and answers from a new snapshot`() throws {
        // What the blast radius turns on: a resident server holding a snapshot
        // keeps it, and only a reload — here, a new server over a changed file
        // — re-decides what is admitted.
        let rejected = try stage.configured("""
        [cli.rewritten]
        executable = "./agent"
        args = ["{task}"]
        task_delivery = "argv"
        """)
        let before = try capabilityAnswer(from: rejected)
        let rejectedRow = try #require(before.row("rewritten"), "\(before.raw)")
        #expect(rejectedRow["configuration-admission"] == "rejected",
                "a relative image has no stable base and never enters a snapshot")

        let accepted = try stage.configured("""
        [cli.rewritten]
        executable = "/bin/sh"
        args = ["{task}"]
        task_delivery = "argv"
        """)
        let after = try capabilityAnswer(from: accepted)

        let acceptedRow = try #require(after.row("rewritten"), "\(after.raw)")
        #expect(acceptedRow["configuration-admission"] == "accepted")
        #expect(before.snapshotRevision != after.snapshotRevision,
                "a different configuration is a different snapshot, and the answer says so")
    }
}
//: @use-case:end capabilities.a_row_never_contradicts_the_configuration_that_is_loaded
