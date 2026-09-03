//: @use-case:dispatch.lifecycle.an_ending_carries_its_evidence_and_disturbs_nothing_else
import Foundation
import Testing

/// The journey for
/// `dispatch.lifecycle.an_ending_carries_its_evidence_and_disturbs_nothing_else`.
///
/// The row claims an ending brings the verdict's evidence with it, leaves the
/// dispatch's own facts exactly as they were recorded, and touches no other
/// dispatch at all.
///
/// "Touches no other dispatch" is the part that needs a real run. In a test with
/// one record there is nothing an ending could damage; here two dispatches are
/// genuinely live at once, in one process, over one store, and one of them ends
/// while the other is still going.
@Suite
struct AnEndingDisturbsNothingElseJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    @Test func `an ending keeps its evidence and the dispatch's own facts`() throws {
        let granted = URL(fileURLWithPath: stage.path("granted"))
        try FileManager.default.createDirectory(at: granted, withIntermediateDirectories: true)
        let speaking = stage.path("speaking-pids")
        let untouched = stage.path("untouched-pids")
        let environment = try stage.configured(
            stage.backend("speaker", running: try stage.script(
                "speaker", "printf 'I got this far\\n'\n" + loiteringWorker(recording: speaking)))
            + stage.backend("bystander", running: try stage.script(
                "bystander", loiteringWorker(recording: untouched))))

        let run = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "say something first", "backend": "speaker",
                          "workspace": granted.path]) },
            { _ in .call(id: 3, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "mind your own business", "backend": "bystander",
                          "workspace": NSNull()]) },
            { replies in
                _ = processesRecorded(in: speaking)
                _ = processesRecorded(in: untouched)
                return .call(id: 4, "dispatch_cancel", ["id": identifier(replies[2])])
            },
            { replies in .call(id: 5, "dispatch_status", ["id": identifier(replies[3])]) },
            { _ in .call(id: 6, "dispatch_cancel", ["id": "d_\(UUID().uuidString)"]) },
        ], environment: environment)

        defer {
            stopSurvivors(processesRecorded(in: speaking) + processesRecorded(in: untouched))
        }
        let ended = try #require(run[4]).text

        #expect(ended.contains("verdict: cancelled (exit_code_only)"),
                "the ending carries how much the judgement is worth, not merely a state")
        #expect(ended.contains("diagnostic: cancelled.requested"),
                "and what it was about")
        #expect(ended.contains("backend: speaker"))
        #expect(ended.contains("workspace: \(granted.path)"),
                "the grant survived the ending exactly as it was recorded")
        #expect(spokenOnStdout(ended).contains("I got this far"),
                "and so did what the worker managed to say before it was stopped")

        let id = identifier(run[2])
        #expect(storedRecord(id, under: records)?["task"] as? String == "say something first",
                "the task the dispatch was accepted with is still the task on the record")

        let bystander = try #require(run[5]).text
        #expect(bystander.contains("state: running"),
                "the other dispatch went on exactly as it was")
        #expect(bystander.contains("backend: bystander"))
        #expect(!bystander.contains("verdict:"))
    }

    @Test func `settling an identifier nobody wrote down is refused rather than invented`() throws {
        let environment = try stage.configured(
            stage.backend("talker", running: try stage.script("talker", "printf 'done\\n'")))
        let neverIssued = "d_\(UUID().uuidString)"

        let asked = try ask([.initialize, .initialized,
                             .call(id: 2, "dispatch_cancel", ["id": neverIssued])],
                            environment: environment)
        let answer = try #require(asked[2])

        #expect(answer.isError)
        #expect(answer.text.contains("refused: no such dispatch: \(neverIssued)"))
        #expect(dispatchDirectories(under: records).isEmpty,
                "and nothing was brought into existence in order to be ended")
    }
}
//: @use-case:end dispatch.lifecycle.an_ending_carries_its_evidence_and_disturbs_nothing_else
