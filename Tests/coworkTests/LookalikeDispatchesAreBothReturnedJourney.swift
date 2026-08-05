//: @use-case:dispatch.enumeration.two_dispatches_that_read_alike_are_both_returned
import Foundation
import Testing

/// The journey for
/// `dispatch.enumeration.two_dispatches_that_read_alike_are_both_returned`.
///
/// `list` does not prove a lost write was accepted. A row matching your task,
/// backend and workspace proves that SOME matching dispatch exists — not that it
/// is the one whose response you lost. The trap is sequential as much as
/// concurrent: an identical dispatch run yesterday still reads identically to
/// one issued a second ago.
///
/// Two tasks that share a whole preview AND an exact byte length are the case
/// that makes it undeniable, and the honest answer is to return both and select
/// neither. A tie-break invented here would be worse than the ambiguity: round 5
/// declined a task hash for exactly that reason, because a stable hash becomes a
/// new correlator and discloses equality across sensitive tasks while still not
/// distinguishing duplicate invocations.
///
/// So the row sends the caller to `status`, where the exact text is — and the
/// last test holds this build to that, because a non-claim with nowhere to send
/// the caller is not a contract.
@Suite
struct LookalikeDispatchesAreBothReturnedJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// Two tasks with four kilobytes of identical opening and one differing
    /// byte at the very end, so their previews and their lengths are equal and
    /// only the part no preview reaches is not.
    private static let shared = "LIST JOURNEY: two jobs that read alike "
        + String(repeating: "s", count: 4000)
    private static let one = shared + "A"
    private static let other = shared + "B"

    @Test func `two dispatches sharing a whole preview and a byte length are both returned`()
        throws
    {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let granted = URL(fileURLWithPath: stage.path("granted"))
        try FileManager.default.createDirectory(at: granted, withIntermediateDirectories: true)
        let environment = try stage.configured(
            stage.backend("list_journey_talker",
                          running: try stage.script("talker", "printf 'LIST JOURNEY: spoke\\n'")))

        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": Self.one, "backend": "list_journey_talker",
                          "workspace": granted.path]) },
            { _ in .call(id: 3, "dispatch",
                         ["task": Self.other, "backend": "list_journey_talker",
                          "workspace": granted.path]) },
            { replies in .call(id: 4, "wait",
                               ["id": replies[2]?.text ?? "", "timeout_seconds": 20]) },
            { replies in .call(id: 5, "wait",
                               ["id": replies[3]?.text ?? "", "timeout_seconds": 20]) },
        ], environment: environment)
        let first = try #require(ran[2]).text
        let second = try #require(ran[3]).text
        #expect(first != second, "cowork minted one identifier for two dispatches")

        let page = try listedPage(from: environment, maxRows: 20)
        let a = try #require(page.row(first), "the first candidate is missing: \(page.raw)")
        let b = try #require(page.row(second), "the second candidate is missing: \(page.raw)")

        #expect(a["task-display"] == b["task-display"],
                "the previews really are identical, so the ambiguity under test is real")
        #expect(a["task-bytes"] == "\(Self.one.utf8.count)")
        #expect(b["task-bytes"] == "\(Self.other.utf8.count)")
        #expect(a["task-truncated"] == "true",
                "and the row says recognition is incomplete rather than implying it is whole")
        #expect(a["backend-display"] == b["backend-display"])
        #expect(a["workspace-display"] == b["workspace-display"])
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `the exact task is reachable behind status, which is where the row sends a caller`()
        throws
    {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try stage.configured(
            stage.backend("list_journey_talker",
                          running: try stage.script("talker", "printf 'LIST JOURNEY: spoke\\n'")))

        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": Self.one, "backend": "list_journey_talker",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": replies[2]?.text ?? "", "timeout_seconds": 20]) },
            { replies in .call(id: 4, "status", ["id": replies[2]?.text ?? ""]) },
        ], environment: environment)

        let read = try #require(ran[4]).text
        #expect(read.contains(Self.one),
                """
                    a bounded preview is only an honest answer while the exact text is \
                    somewhere a caller can go for it — otherwise `list` sends them nowhere
                    """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
}
//: @use-case:end dispatch.enumeration.two_dispatches_that_read_alike_are_both_returned
