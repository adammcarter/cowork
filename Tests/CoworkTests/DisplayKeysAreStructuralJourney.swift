//: @use-case:dispatch.enumeration.display_fields_are_structurally_display_only
import Foundation
import Testing

/// The journey for
/// `dispatch.enumeration.display_fields_are_structurally_display_only`.
///
/// Round 3's decisive counter: a real path containing one backslash renders
/// with two, and on macOS the rendered string can name a DIFFERENT valid path.
/// A field spelled `workspace:` that carries a rendering is a working trap for
/// any machine consumer that copies it into `dispatch(workspace:)`. Prose
/// cannot stop that; the surface must. On a `key: value` text wire the key IS
/// the structure, so the transformed fields are `task-display:`,
/// `workspace-display:` and `backend-display:`, and the old keys are REMOVED —
/// not aliased, not accepted, not emitted beside the new ones.
///
/// `task-bytes`, `task-truncated` and `workspace-truncated` keep their names
/// because they never lied: they state facts about the RAW values.
@Suite
struct DisplayKeysAreStructuralJourney {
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

    /// Every key a success row may carry, exactly as the v5 grammar spells
    /// them. Spelled here independently of the parser, so the assertion is
    /// against the design and not against the harness agreeing with itself.
    private static let successKeys: Set<String> = [
        "id", "backend-display", "state", "generation", "verdict", "containment",
        "settlement", "persistence", "intent-display", "task-display", "task-bytes",
        "task-truncated",
        "workspace-display", "workspace-truncated",
    ]

    @Test func `the wire carries display keys and the old keys are gone`() throws {
        try plant(PlantedRecord(id: plantedIdentifier(1),
                                task: "ESCAPE JOURNEY: an ordinary planted record",
                                workspacePath: "/tmp/escape-journey"),
                  under: records)

        let page = try listedPage(from: try stagedEnvironment(), maxRows: 20)
        #expect(!page.isError, "\(page.raw)")

        var keys: [String] = []
        for line in page.raw.split(separator: "\n", omittingEmptySubsequences: true) {
            guard line.contains(":") else { continue }
            keys.append(String(line.prefix(while: { $0 != ":" })))
        }
        for wanted in ["task-display", "workspace-display", "backend-display"] {
            #expect(keys.contains(wanted), "the wire has no `\(wanted):` line: \(page.raw)")
        }
        for removed in ["task", "workspace", "backend"] {
            #expect(!keys.contains(removed),
                    """
                        the old `\(removed):` key is still on the wire — removed means \
                        removed, not aliased: \(page.raw)
                        """)
        }
        for kept in ["task-bytes", "task-truncated", "workspace-truncated"] {
            #expect(keys.contains(kept), "`\(kept)` kept its name and is missing: \(page.raw)")
        }
        // Exactly once each, spelled exactly — a duplicate display key or a
        // suffix variant is a second place for a different value to hide.
        for display in ["task-display", "workspace-display", "backend-display"] {
            #expect(keys.filter { $0 == display }.count == 1,
                    "`\(display)` appears \(keys.filter { $0 == display }.count) times")
        }
        #expect(!keys.contains { $0.hasPrefix("task-display-") || $0.hasPrefix("workspace-display-")
            || $0.hasPrefix("backend-display-") },
                "a suffix variant of a display key is on the wire: \(keys)")
        #expect(Set(keys.filter { $0 != "cursor" }).isSubset(of: Self.successKeys),
                "a key outside the v5 grammar is on the wire: \(keys)")
    }

    @Test func `a backslash task reads differently in list than the exact value behind status`()
        throws
    {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try stagedEnvironment()
        let task = #"ESCAPE JOURNEY: render C:\temp\new exactly once"#

        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": task, "backend": "escape_journey_talker",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
            // THE CALL CHANGED, AND THE CLAIM DID NOT.
            //
            // This asked plain `status` and found the exact task in the default
            // reply, because until `7d0ec2d` cowork put the whole task there raw. It
            // does not any more: the default carries a bounded, escaped head and
            // the exact bytes are asked for by name. The claim this test makes —
            // that a backslash task READS DIFFERENTLY in `list` than the exact
            // value behind `status` — is unchanged; only where `status` keeps
            // that exact value has moved.
            { replies in .call(id: 4, "dispatch_status",
                               ["id": identifier(replies[2]), "detail": "with_full_task"]) },
            { replies in .call(id: 5, "dispatch_status", ["id": identifier(replies[2])]) },
        ], environment: environment)
        let id = identifier(ran[2])

        let page = try listedPage(from: environment, maxRows: 20)
        let row = try #require(page.row(id), "the dispatch is not in the listing: \(page.raw)")
        let content = try #require(row.display("task"), "no task-display line: \(page.raw)")

        #expect(content == #"ESCAPE JOURNEY: render C:\\temp\\new exactly once"#,
                "each backslash renders as exactly two: \(content.debugDescription)")
        #expect(content != task,
                "the rendering equals the operational value, so nothing distinguishes them")
        #expect(row["task-truncated"] == "false",
                "transformed is not truncated: every raw scalar is represented")
        #expect(exactTask(in: try #require(ran[4]).text) == task,
                "the exact task — one backslash each — is not behind status")
        // NEW, and the reason the update is a strengthening rather than a
        // repair: the contrast this test was written to prove now exists INSIDE
        // one `status` reply as well as between `list` and `status`. The head a
        // caller reads by default doubles the backslashes exactly as a list row
        // does; the exact value, asked for by name, does not. A build that
        // rendered the head raw would satisfy the assertion above and fail here.
        let byDefault = try #require(ran[5]).text
        #expect(fact("task-display", in: byDefault)
            == "\u{2068}" + #"ESCAPE JOURNEY: render C:\\temp\\new exactly once"# + "\u{2069}",
                "the default head does not double the backslashes: \(byDefault)")
        #expect(exactTask(in: byDefault) == nil,
                "the default reply carries the exact task after all, so nothing was bounded")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `a backslash workspace path is display only and complete is not truncated`() throws {
        // Planted: a path with backslashes is legal on POSIX and no journey
        // needs a real directory to exist for the row to render it.
        let path = #"/tmp/escape journey\new\folder"#
        try plant(PlantedRecord(id: plantedIdentifier(1),
                                task: "ESCAPE JOURNEY: a planted record",
                                workspacePath: path),
                  under: records)

        let page = try listedPage(from: try stagedEnvironment(), maxRows: 20)
        let row = try #require(page.row(plantedIdentifier(1)), "\(page.raw)")
        let content = try #require(row.display("workspace"),
                                   "no workspace-display line: \(page.raw)")

        #expect(content == #"/tmp/escape journey\\new\\folder"#,
                "the rendered path is not the canonical rendering: \(content.debugDescription)")
        #expect(content != path,
                "the rendered path equals the real one, which is the round-3 trap verbatim")
        #expect(row["workspace-truncated"] == "false",
                "a transformed but COMPLETE path is not truncated — the flag is about raw scalars")
    }

    @Test func `the tool description says display values are presentation only`() throws {
        let replies = try ask([.initialize, .initialized,
                               .request(id: 2, method: "tools/list")],
                              environment: try stagedEnvironment())
        let tools = try #require(replies[2])
        let list = try #require(tools.tool("dispatch_list"), "the list tool is not served")
        let description = (list["description"] as? String) ?? ""

        #expect(description.contains("display"),
                """
                    the tool description never says the rendered fields are display \
                    values: \(description)
                    """)
        #expect(description.contains("status"),
                "and it must send a caller to `status` for the exact values: \(description)")
    }
}
//: @use-case:end dispatch.enumeration.display_fields_are_structurally_display_only
