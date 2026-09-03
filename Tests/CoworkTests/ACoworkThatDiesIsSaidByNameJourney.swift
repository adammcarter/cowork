//: @use-case:infra.daemon.a_cowork_that_dies_is_said_by_name
import CryptoKit
import Darwin
import Foundation
import Testing

/// The journey for `infra.daemon.a_cowork_that_dies_is_said_by_name`.
///
/// One cowork serving seven sessions is one process whose death is seven
/// sessions' problem, which is the honest cost of the shape. What must NOT
/// happen is silence: a session waiting on a call when the daemon goes would
/// wait forever for a reply nobody is going to send, and an agent that is
/// waiting looks exactly like an agent that is working.
///
/// So the shim answers every request the session is still waiting on, by name,
/// and says what happened to the workers. The next session starts a fresh cowork
/// and the records the dead one left are reported by the durability rules that
/// were already there — reconciled on the way up, not invented on the way in.
@Suite struct ACoworkThatDiesIsSaidByNameJourney {

    @Test func aSessionIsToldByNameWhenItsCoworkGoesAway() throws {
        let stage = try JourneyStage()
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(stage.backend(
            "slow", running: try stage.script("slow", """
            #!/bin/sh
            echo $$ >> \(pids)
            sleep 30
            """)))
        defer { stopTheDaemon(servingIn: environment) }

        let session = try PostedClient(environment: environment, mode: "connect")
        defer { session.stop() }
        session.post(Message.call(id: 1, "dispatch_start", [
            "task": "run for a while", "backend": "slow",
            "workspace": NSNull(), "intent": "Be running when cowork dies"]))
        let minted = try #require(session.reply(to: 1, within: 20))
        let identifier = dispatchIdentifier(in: minted.text)
        #expect(!identifier.isEmpty)

        let run = daemonRunDirectory(besidesConfigurationAt: environment["COWORK_CONFIG"]!)
        let daemon = try #require(daemonProcess(in: run))

        // A call the session is WAITING on when the daemon goes. `dispatch_wait`
        // is the one an agent is most often inside — it is the call that holds.
        session.post(Message.call(id: 2, "dispatch_wait",
                                  ["id": identifier, "timeout_seconds": 30]))
        usleep(500_000)
        kill(daemon, SIGKILL)

        let answer = try #require(session.reply(to: 2, within: 20),
                                  "a session waiting on a call was left waiting forever when its cowork died")
        let said = "\(answer)"
        #expect(said.contains("went away"),
                "the session was answered, but not told what had happened")

        // A LATER SESSION STARTS A FRESH COWORK, and reports what the dead one
        // left by the rules that were already there.
        let after = try attaching([{ _ in Message.call(id: 1, "dispatch_list", ["scope": "global"]) }],
                                  environment: environment)
        #expect((after.replies[1]?.text ?? "").contains(identifier),
                "the record the dead cowork left was not reported at all")
    }
}
//: @use-case:end infra.daemon.a_cowork_that_dies_is_said_by_name
