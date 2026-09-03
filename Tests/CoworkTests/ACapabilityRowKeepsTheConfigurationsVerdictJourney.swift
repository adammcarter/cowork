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

        [cli.refused]
        executable = "./agent-somewhere-relative"
        args = ["{task}"]
        task_delivery = "argv"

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
            { _ in .call(id: 2, "backend_list", [:]) },
            { _ in change(); return .call(id: 3, "backend_list", [:]) },
        ], environment: try configured())
        return (CapabilityAnswer(replies[2] ?? [:]), CapabilityAnswer(replies[3] ?? [:]))
    }

    // MARK: The reader's verdict, reported and not recomputed

    @Test func `reports the reader's admission of a reviewed stream-json row`() throws {
        let answer = try capabilityAnswer(from: try configured())

        let row = try #require(answer.row("unbuildable"), "\(answer.raw)")
        #expect(row["configuration-admission"] == "accepted")
        #expect(row.display("configuration-rejection") == nil,
                "a reviewed delivery must not retain the old rejection")
    }

    @Test func `preflights an admitted stream-json row as an ordinary CLI`() throws {
        // `/bin/sh` is present and executable, so a build that looked anyway
        // would have something flattering to say — which is exactly why it must
        // not look. A backend the configuration rejected is not described by a
        // filesystem word at all.
        let answer = try capabilityAnswer(from: try configured())

        let row = try #require(answer.row("unbuildable"), "\(answer.raw)")
        #expect(row["launch-preflight"] == "candidate")
        #expect(row["reachability"] == "not_applicable")
        #expect(row.display("launch-path") == "/bin/sh",
                "admission gives the row the ordinary frozen CLI pathname")
    }

    @Test func `obeys the state matrix on every row it answers`() throws {
        // The whole matrix, over every shape at once. Written as implications
        // rather than as one expected blob, so a build that invents a
        // combination fails on the combination it invented.
        let answer = try capabilityAnswer(from: try configured())
        #expect(!answer.rows.isEmpty, "\(answer.raw)")

        // Which arms this run actually entered. `!rows.isEmpty` is not enough
        // and was the hole: a build that deleted every rejected backend from
        // the answer left the accepted rows alone satisfying the check, the
        // loop never reached the rejected arms, and the matrix passed while
        // saying nothing. The test's own name admits the limit — it constrains
        // every row it ANSWERS — so which rows must BE answered is asserted
        // separately, below.
        var exercised: Set<String> = []

        for row in answer.rows {
            let transport = row["transport"] ?? "missing"
            let configuration = row["configuration-admission"] ?? "missing"
            let preflight = row["launch-preflight"] ?? "missing"
            let reachability = row["reachability"] ?? "missing"
            let shape = """
                \(row.backend): \(transport)/\(configuration) -> \
                \(preflight)/\(reachability)
                """

            exercised.insert("\(transport)/\(configuration)")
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

        // The arms this fixture exists to exercise were reached. Without this,
        // every assertion above is conditional on a row being present, and the
        // one way to make the whole test vacuous — drop the rejected rows — is
        // the one thing it would not report.
        #expect(exercised.contains("cli/accepted"), "no accepted CLI row was measured: \(exercised)")
        #expect(exercised.contains("cli/rejected"), """
            no configuration-rejected CLI row reached the matrix, so every rejected-row rule \
            above passed without being read. The fixture configures one; the answer carried \
            \(answer.backends.sorted()): \(answer.raw)
            """)
        #expect(exercised.contains("endpoint/accepted"),
                "no endpoint row was measured: \(exercised)")
    }

    @Test func `a rejected row is never given a filesystem verdict`() throws {
        // The second opinion ADR 005 exists to forbid, at the layer it lives:
        // `rejectedCLI` writes one constant, and a build that looked at the
        // filesystem here would be letting a good `stat` speak about a row the
        // reader refused. The matrix arm above pins the same constant; this
        // states it as its own promise so the reason survives the fixture.
        let answer = try capabilityAnswer(from: try configured())

        let row = try #require(answer.row("refused"), "\(answer.raw)")
        #expect(row["configuration-admission"] == "rejected", "\(row.fields)")
        #expect(row["launch-preflight"] == "not_performed(configuration_rejected)", """
            a configuration-rejected row carries a filesystem word. Whatever it says, it is a \
            fresh look overruling the reader's refusal on a row this server would not serve \
            from: \(row.fields)
            """)
        // And no basis line, because there was no look to have a basis.
        #expect(row["launch-preflight-basis"] == nil, """
            a rejected row claims an evidence basis for a look that was never performed: \
            \(row.fields)
            """)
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

    // MARK: The reader's reason, carried across word for word

    @Test func `carries each rejected row's own reason rather than a word invented here`()
        throws
    {
        // `configuration-admission: rejected` is the easy half, and every arm
        // above stops there. The half that costs somebody an afternoon is WHY,
        // and the reason is the READER's: it names the spelling the person
        // actually typed, which is the one thing they need to see to fix it.
        //
        // Three rows refused for three different reasons, in one answer, so the
        // assertion is about DISTINCTNESS as much as content. A build that put
        // its own constant here — anything computed at the rendering site
        // rather than carried from the reader — collapses all three into one
        // sentence and is caught by the pairwise check below, whichever
        // sentence it happens to choose. Asserting a fixed English string
        // instead would only catch the constants that differ from the one this
        // build already writes.
        let answer = try capabilityAnswer(from: try stage.configured("""
        [cli.relative]
        executable = "./agent-somewhere-relative"
        args = ["{task}"]
        task_delivery = "argv"

        [cli.unsearchable]
        executable = "a-command-no-reviewed-path-holds"
        args = ["{task}"]
        task_delivery = "argv"

        [cli.blank]
        executable = ""
        args = ["{task}"]
        task_delivery = "argv"
        """))

        var reasons: [String: String] = [:]
        for name in ["relative", "unsearchable", "blank"] {
            let row = try #require(answer.row(name), "\(answer.raw.prefix(800))")
            #expect(row["configuration-admission"] == "rejected", "\(answer.raw.prefix(800))")
            reasons[name] = try #require(row.display("configuration-rejection"), """
            a rejected row carries no reason at all, so a caller is told the row is refused and \
            never which of its lines did it: \(answer.raw.prefix(800))
            """)
        }

        // Each one names what its own row spelled. That is the property a
        // constant cannot have, and the property that makes the answer useful.
        #expect(reasons["relative"]?.contains("./agent-somewhere-relative") == true,
                "the relative row's reason does not name what was typed: \(reasons)")
        #expect(reasons["unsearchable"]?.contains("a-command-no-reviewed-path-holds") == true,
                "the unsearchable row's reason does not name what was typed: \(reasons)")
        #expect(Set(reasons.values).count == 3, """
        three rows refused for three different reasons carry \(Set(reasons.values).count) \
        distinct sentence(s) between them. A reason computed at the rendering site says the same \
        thing about every refusal and tells a caller nothing they did not already know from \
        `rejected`: \(reasons)
        """)
    }
}
//: @use-case:end capabilities.a_row_never_contradicts_the_configuration_that_is_loaded
