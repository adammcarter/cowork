//: @use-case:dispatch.containment.a_worker_does_not_outlive_the_dispatch_or_reach_past_its_own_handles
import Foundation
import Testing

/// The journey for
/// `dispatch.containment.a_worker_does_not_outlive_the_dispatch_or_reach_past_its_own_handles`.
///
/// Four promises about what a worker is born holding and what it leaves behind,
/// and not one of them exists below a real `posix_spawn`. A process group, an
/// inherited descriptor and a signal mask are properties of a process; asking a
/// stub what it was passed proves the arguments were assembled, never that the
/// kernel honoured them.
///
/// The survivor half is the one measured on the built product and found broken:
/// an agent CLI's real work is usually a grandchild, so ending the child alone
/// left work running with nothing owning it. The worker here therefore starts a
/// helper of its own and exits immediately, which is the shape that failed.
///
/// The row's fifth outcome — that a SIGKILLed cowork runs no cleanup at all —
/// is stated rather than tested. There is nothing to drive: the failure is the
/// absence of a guardian outside cowork, and no journey can observe a mechanism
/// that was deliberately not built.
@Suite
struct AWorkerDoesNotOutliveItsDispatchJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func statusAfterRunning(_ worker: String, named name: String,
                                    task: String = "do your work") throws -> String {
        let environment = try stage.configured(
            stage.backend(name, running: try stage.script(name, worker)))
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": task, "backend": name, "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
        ], environment: environment)
        return try #require(replies[3]).text
    }

    @Test func `nothing the run started is still going once the run has returned`() throws {
        // No job control, so the helper stays in the worker's own group — the
        // ordinary case, and the one that must not survive. A worker that
        // exits immediately is what makes this about the GROUP rather than
        // about the child: kill only the child and the helper lives on.
        let survivors = stage.path("helpers")
        let status = try statusAfterRunning("""
        sleep 60 &
        echo $! > '\(survivors)'
        sleep 45 &
        echo $! >> '\(survivors)'
        echo 'I-HAVE-LEFT-HELPERS-BEHIND'
        """, named: "prolific")

        let helpers = processesRecorded(in: survivors)
        // Killed whatever the outcome, so a build that lets them survive does
        // not leave two sleeping processes on the machine for a minute.
        defer { for pid in helpers { kill(pid, SIGKILL) } }

        #expect(helpers.count == 2, "the worker never recorded the helpers it started")
        #expect(status.contains("verdict: succeeded"))
        #expect(allGone(helpers), "the group goes, not merely the child")
    }

    @Test func `a worker leads its own process group, so it can be stopped alone`() throws {
        let status = try statusAfterRunning("""
        echo "pid=$$"
        echo "pgid=$(ps -o pgid= -p $$ | tr -d ' ')"
        """, named: "grouped")

        let said = spokenOnStdout(status)
        let facts = Dictionary(uniqueKeysWithValues: said
            .split(separator: "\n")
            .compactMap { line -> (String, String)? in
                let parts = line.split(separator: "=", maxSplits: 1)
                guard parts.count == 2 else { return nil }
                return (String(parts[0]), String(parts[1]))
            })
        let pid = try #require(facts["pid"])
        #expect(facts["pgid"] == pid,
                "the worker leads its own group, so the group can be signalled without cowork")
    }

    @Test func `a descriptor cowork holds is not the worker's to read`() throws {
        // A second dispatch is left running for the whole of this, so cowork is
        // genuinely holding pipe ends of its own while the reporting worker is
        // spawned. Without that there is nothing for the child to have
        // captured, and the journey would pass on an empty machine.
        let occupied = stage.path("the-occupied-worker")
        let backends = stage.backend("occupier", running: try stage.script("occupier", """
        echo $$ > '\(occupied)'
        sleep 20
        """)) + stage.backend("prying", running: try stage.script("prying", """
        n=3
        while [ $n -le 20 ]; do
          if [ -e /dev/fd/$n ]; then echo "INHERITED $n"; fi
          n=$((n+1))
        done
        echo 'LOOKED-AT-EVERY-NUMBER'
        """))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "hold your handles open", "backend": "occupier",
                          "workspace": NSNull()]) },
            { _ in .call(id: 3, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "look for what is not yours", "backend": "prying",
                          "workspace": NSNull()]) },
            { replies in .call(id: 4, "dispatch_wait",
                               ["id": identifier(replies[3]), "timeout_seconds": 30]) },
        ], environment: try stage.configured(backends))

        let occupiers = processesRecorded(in: occupied)
        defer { for pid in occupiers { kill(pid, SIGKILL) } }
        #expect(!occupiers.isEmpty, "the other dispatch never started, so nothing was held")

        let said = spokenOnStdout(try #require(replies[4]).text)
        #expect(said.contains("LOOKED-AT-EVERY-NUMBER"), "the worker did the looking")
        #expect(!said.contains("INHERITED"),
                "one dispatch cannot capture another's pipe ends and strand it")
    }

    @Test(arguments: [("TERM", 15), ("PIPE", 13)])
    func `a worker is born with no signal blocked or ignored`(named: String, number: Int) throws {
        // Asked of the worker itself, because a mask and a disposition are
        // both invisible from outside: the only way to learn a signal would
        // have been delivered is to deliver it. A worker carrying cowork's own
        // mask could not be stopped by that signal, and containment would then
        // depend on whatever cowork happened to be holding.
        let status = try statusAfterRunning("""
        kill -\(named) $$
        echo 'SURVIVED-A-SIGNAL-THAT-SHOULD-HAVE-ENDED-ME'
        """, named: "signalled\(named)")

        #expect(status.contains("diagnostic: signal=\(number)"),
                "the worker was ended by the signal it sent itself")
        #expect(!spokenOnStdout(status).contains("SURVIVED"))
    }
}
//: @use-case:end dispatch.containment.a_worker_does_not_outlive_the_dispatch_or_reach_past_its_own_handles
