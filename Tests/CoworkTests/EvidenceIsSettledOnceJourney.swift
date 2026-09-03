import Foundation
import Testing

/// The journey for
/// `dispatch.lifecycle.the_evidence_for_an_ending_is_settled_once_and_never_silently`.
///
/// The row claims that whether a worker's final evidence has been written down
/// is a fact of its own — never read off the ending — that it is written exactly
/// once, and that a terminal record whose evidence has not arrived is visibly
/// unsettled rather than looking final while being incomplete.
///
/// The gap between the two facts only exists in a real run. An ending is
/// committed before the worker is signalled, and the transcript arrives after
/// the worker has actually stopped — so a record that has ended and not yet
/// settled is something a live process passes through, and nothing that never
/// spawns can produce it.
///
/// Two outcomes are NOT proven here. That a settlement which could not be
/// written releases its waiters with the fault needs the write to fail inside a
/// window one guardian call wide, which cannot be arranged from outside the
/// process. And that two paths reaching one ending settle it once is shown here
/// only by its consequence — the transcript is not replaced by an empty one —
/// because which path arrived second is not visible to a caller. Both are pinned
/// in `RegistrySettlementTests`.
@Suite
struct EvidenceIsSettledOnceJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    @Test func `whether the evidence has arrived is its own answer, not the ending's`() throws {
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(
            stage.backend("loiterer", running: try stage.script("loiterer",
                                                                loiteringWorker(recording: pids)))
            + stage.backend("talker", running: try stage.script("talker", "printf 'all said\\n'")))

        let run = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "loiter", "backend": "loiterer", "workspace": NSNull()]) },
            { replies in
                _ = processesRecorded(in: pids)
                return .call(id: 3, "dispatch_status", ["id": identifier(replies[2])])
            },
            { _ in .call(id: 4, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "speak", "backend": "talker", "workspace": NSNull()]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": identifier(replies[4]), "timeout_seconds": 20]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }

        let live = try #require(run[3]).text
        #expect(live.contains("state: running"))
        #expect(live.contains("output: pending"),
                "still being said, and said so rather than shown as an empty transcript")

        let finished = try #require(run[5]).text
        #expect(finished.contains("state: succeeded"))
        #expect(finished.contains("output: complete"),
                "and a separate answer for whether everything the worker said has been kept")
    }

    @Test func `a record that has ended and not yet settled says so, rather than looking final`()
        throws
    {
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(
            stage.backend("stubborn", running: try stage.script("stubborn", stubbornWorker(pids))))

        // The window opens when the ending is committed and closes when the
        // worker's evidence has been written, and a worker that ignores being
        // asked to stop holds it open for the whole grace it is owed. No caller
        // can ask inside it, because `cancel` does not answer until the far
        // side of it — so it is caught on the record.
        let caught = watchRecords(under: records,
                                  forText: "\"settlement\":\"pending\",\"state\":\"cancelled\"")
        let stopped = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "refuse to stop", "backend": "stubborn", "workspace": NSNull()]) },
            { replies in
                _ = processesRecorded(in: pids)
                return .call(id: 3, "dispatch_cancel", ["id": identifier(replies[2])])
            },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let unsettled = try #require(caught.text,
                                     "the unsettled ending was never seen, so this proved nothing")

        #expect(unsettled.contains("\"state\":\"cancelled\""),
                "the ending had already won")
        #expect(unsettled.contains("\"settlement\":\"pending\""),
                "and the evidence for it had not arrived, which is a different fact and is said out loud")

        let after = try #require(stopped[3]).text
        #expect(after.contains("state: cancelled"))
        #expect(after.contains("output: complete"),
                "the caller is answered on the far side of the window, with both facts in")
    }

    @Test func `the transcript an ending settled is not replaced by a later arrival`() throws {
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(
            stage.backend("speaker", running: try stage.script(
                "speaker", "printf 'said before it was stopped\\n'\n"
                    + loiteringWorker(recording: pids))))

        let stopped = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "speak then loiter", "backend": "speaker",
                          "workspace": NSNull()]) },
            { replies in
                _ = processesRecorded(in: pids)
                return .call(id: 3, "dispatch_cancel", ["id": identifier(replies[2])])
            },
            { replies in
                // Long enough for the worker's own exit to reach the registry
                // behind the cancellation. It arrives with nothing to say, and
                // the record it meets is already settled.
                usleep(500_000)
                return .call(id: 4, "dispatch_status", ["id": identifier(replies[2])])
            },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let settled = try #require(stopped[3]).text
        let later = try #require(stopped[4]).text

        #expect(spokenOnStdout(settled).contains("said before it was stopped"))
        #expect(settled == later,
                """
                a second arrival would have replaced a real transcript with an empty one, \
                after the waiters the first released had already gone
                """)
        #expect(later.contains("output: complete"),
                "and the settlement stays complete rather than being reopened")
    }

    /// A worker that ignores being asked to stop, and has to be made to.
    ///
    /// It holds open the window between the ending being committed and the
    /// evidence for it arriving, which is the only reason a journey outside the
    /// process can see that window at all.
    private func stubbornWorker(_ pids: String) -> String {
        """
        trap '' TERM
        printf '%s\\n' "$$" > '\(pids)'
        i=0
        while [ $i -lt 600 ]; do
            sleep 0.2
            i=$((i+1))
        done
        """
    }
}
