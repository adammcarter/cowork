//: @use-case:protocol.a_client_abandoning_a_call_stops_coworks_wait_and_nothing_else
import Foundation
import Testing

/// A CLIENT THAT NO LONGER WANTS THE ANSWER — AND A WORKER THAT NEVER FINDS OUT.
///
/// Two different things wear the word "cancel" here and only one of them is
/// this:
///
/// ```
///   dispatch_cancel            an ENDING cowork commits. the worker is
///                              stopped and the record says so.
///   notifications/cancelled    the CLIENT abandons a request it made.
///                              cowork stops waiting. nothing else.
/// ```
///
/// The second is advisory in the specification's own words — best-effort, never
/// a guarantee, and never something that changes what a worker did. So the arms
/// below assert an absence and an identity: no reply is ever sent for the
/// abandoned request, and the dispatch's record is byte-for-byte what it was.
///
/// **The discriminating fact is the limit.** The wait asks for eight seconds; a
/// build that ignored the cancellation would answer at eight and this journey
/// waits past that before concluding. A build that "cancelled" by answering
/// early would fail the same arm from the other side.
@Suite
struct ACancelledWaitStopsCoworkAndNothingElseJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// Long enough that an uncancelled wait's answer is unmistakable, short
    /// enough that this journey outlives it.
    private static let waitSeconds = 8

    private func recordBytes(_ id: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: stage.path("dispatches"))
            .appendingPathComponent(id).appendingPathComponent("record.json"))
    }

    @Test func `an abandoned wait is never answered, and the dispatch never notices`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("pids")
        let environment = try stage.configured(stage.backend(
            "loiterer", running: try stage.script("loiterer", loiteringWorker(recording: pids))))

        let cowork = try PostedClient(environment: environment)
        defer { cowork.stop() }
        cowork.post(.initialize)
        _ = cowork.reply(to: 1, within: 15)
        cowork.post(.initialized)
        cowork.post(.call(id: 2, "dispatch_start",
                          ["intent": "a cancellation journey", "task": "loiter for a while",
                           "backend": "loiterer", "workspace": NSNull()]))
        let started = try #require(cowork.reply(to: 2, within: 25),
                                   "the dispatch was never accepted")
        let id = dispatchIdentifier(in: started.text)
        let survivors = processesRecorded(in: pids)
        defer { stopSurvivors(survivors) }
        let before = try recordBytes(id)

        // The wait, posted and NOT waited for — the whole shape of this journey.
        cowork.post(.call(id: 3, "dispatch_wait",
                          ["id": id, "timeout_seconds": Self.waitSeconds]))
        // Long enough for cowork to be genuinely inside the wait, and far short
        // of the limit it was given.
        usleep(1_500_000)
        cowork.post(.notification(method: "notifications/cancelled",
                                  params: ["requestId": 3,
                                           "reason": "the caller changed its mind"]))

        // Cowork is still a working server: a cancellation is one request being
        // abandoned and never the session ending.
        cowork.post(.call(id: 4, "dispatch_status", ["id": id]))
        let status = try #require(cowork.reply(to: 4, within: 20), """
        cowork stopped answering after a cancellation. Abandoning one request must cost the \
        session nothing.
        """)

        // Past the limit the abandoned wait asked for. An uncancelled wait
        // answers here; a cancelled one never does.
        let answer = cowork.reply(to: 3, within: TimeInterval(Self.waitSeconds) + 6)

        #expect(answer == nil, """
        cowork answered a request its caller had abandoned. The specification says a \
        cancelled request gets no response, and a reply on the wire for one is the whole \
        feature failing in the only place it is observable: \(answer ?? [:])
        """)
        #expect(try recordBytes(id) == before, """
        the record changed. A caller giving up on an answer must leave the dispatch exactly \
        as it was — the wait touched nothing, so there is nothing for it to undo.
        """)
        #expect(fact("state", in: status.text) == "running", """
        and the dispatch is still running. \(status.text)
        """)
        #expect(!survivors.isEmpty, """
        no worker was ever recorded, so "the worker is untouched" below is vacuously true.
        """)
        #expect(survivors.allSatisfy(stillRunning), """
        the worker went. Cancellation here is the CLIENT abandoning a call, and it must \
        never reach the work — that is `dispatch_cancel`, and it is a different tool.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `another wait on the same dispatch still works afterwards`() throws {
        #expect(canaryIsAbsent)
        // The slot really is given back, and the abandonment took nothing with
        // it: the same caller asks again and is answered on its own terms.
        let pids = stage.path("pids")
        let environment = try stage.configured(stage.backend(
            "loiterer", running: try stage.script("loiterer", loiteringWorker(recording: pids))))

        let cowork = try PostedClient(environment: environment)
        defer { cowork.stop() }
        cowork.post(.initialize)
        _ = cowork.reply(to: 1, within: 15)
        cowork.post(.initialized)
        cowork.post(.call(id: 2, "dispatch_start",
                          ["intent": "a cancellation journey", "task": "loiter for a while",
                           "backend": "loiterer", "workspace": NSNull()]))
        let started = try #require(cowork.reply(to: 2, within: 25))
        let id = dispatchIdentifier(in: started.text)
        let survivors = processesRecorded(in: pids)
        defer { stopSurvivors(survivors) }

        cowork.post(.call(id: 3, "dispatch_wait", ["id": id, "timeout_seconds": 30]))
        usleep(1_500_000)
        cowork.post(.notification(method: "notifications/cancelled",
                                  params: ["requestId": 3]))
        cowork.post(.call(id: 4, "dispatch_wait", ["id": id, "timeout_seconds": 2]))
        let second = try #require(cowork.reply(to: 4, within: 20), """
        a second wait on the same dispatch was never answered after the first was abandoned.
        """)

        #expect(fact("state", in: second.text) == "running", """
        and it comes back with the live dispatch, on its own two-second limit. \(second.text)
        """)
        #expect(second.text.contains("wait"), """
        and it reports its own ceiling running out rather than inheriting the abandoned \
        call's: \(second.text)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a cancellation naming nothing cowork is holding changes nothing`() throws {
        #expect(canaryIsAbsent)
        // Both harmless cases in one session: a request id nobody ever issued,
        // and one that has already been answered. Per the specification each is
        // ignored, and "ignored" has to mean the session carries on.
        let environment = try stage.configured(stage.backend(
            "present", running: try stage.script("present", "exit 0")))

        let cowork = try PostedClient(environment: environment)
        defer { cowork.stop() }
        cowork.post(.initialize)
        _ = cowork.reply(to: 1, within: 15)
        cowork.post(.initialized)

        cowork.post(.notification(method: "notifications/cancelled",
                                  params: ["requestId": 99_999, "reason": "nobody issued this"]))
        cowork.post(.call(id: 2, "dispatch_list", ["scope": "session"]))
        let afterUnknown = try #require(cowork.reply(to: 2, within: 20), """
        a cancellation naming a request nobody issued stopped cowork answering. The \
        specification says it is ignored gracefully.
        """)

        cowork.post(.notification(method: "notifications/cancelled",
                                  params: ["requestId": 2, "reason": "already answered"]))
        cowork.post(.call(id: 3, "dispatch_list", ["scope": "session"]))
        let afterAnswered = try #require(cowork.reply(to: 3, within: 20), """
        a cancellation naming a request that was already answered stopped cowork answering.
        """)

        #expect(!afterUnknown.isError && !afterAnswered.isError, """
        and neither is reported as an error to the next caller: \(afterUnknown) \
        \(afterAnswered)
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end protocol.a_client_abandoning_a_call_stops_coworks_wait_and_nothing_else
