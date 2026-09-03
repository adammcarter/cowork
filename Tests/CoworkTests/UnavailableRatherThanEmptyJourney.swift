//: @use-case:dispatch.output.a_crash_before_the_seal_is_unavailable_not_empty
import Foundation
import Testing

/// The journey for `dispatch.output.a_crash_before_the_seal_is_unavailable_not_empty`.
///
/// This is the price of not spilling to disk periodically, and it was accepted
/// with its eyes open: during execution the bytes live only in memory, so a
/// cowork that dies before it seals loses them. What is NOT acceptable is the
/// answer that costs nothing to give and is a lie —
///
/// ```
///   the worker said nothing        an answer a caller acts on
///   nobody kept what it said       a completely different one
/// ```
///
/// — so the whole of this row is that the second never wears the first's
/// clothes. The uncertainty starts at the beginning of the channel, because
/// once the ring is gone there is no honest coordinate left to name.
///
/// It needs a real process, killed. A cowork that is signalled runs none of its
/// departure: nothing is sealed, nothing is claimed, and the records are left
/// exactly as an outright kill would leave them — which is the only starting
/// position from which a later process's answer means anything.
@Suite
struct UnavailableRatherThanEmptyJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    @Test func `a cowork killed before it sealed says the output is gone, not that there was none`()
        throws
    {
        #expect(canaryIsAbsent)
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(
            stage.backend("speaker", running: try stage.script("speaker", """
            printf 'OUTPUT JOURNEY: read into memory and never sealed\\n'
            \(loiteringWorker(recording: pids))
            """)))

        // Terminated rather than drained: the bytes have been read off the pipe
        // and are sitting in the ring when the process holding them dies.
        let held = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "OUTPUT JOURNEY: speak, then loiter", "backend": "speaker",
                          "workspace": NSNull()]) },
            { replies in
                _ = processesRecorded(in: pids)
                return .call(id: 3, "dispatch_status", ["id": identifier(replies[2])])
            },
        ], environment: environment)

        let id = identifier(held[2])
        #expect(try #require(held[3]).text.contains("state: running"),
                "there was live capture to lose, which is what makes the rest mean anything")
        let orphans = processesRecorded(in: pids)
        defer { stopSurvivors(orphans) }

        // A second cowork over the same root: it holds none of the first one's
        // memory and has only what reached the disk to go on.
        let page = try outputPage(from: environment, id: id, source: "stdout")
        #expect(page.state == "unavailable", "\(page.summary)")
        #expect(page.reason == "owner_lost_before_seal", """
        the reason is the thing a caller acts on — retrying is pointless, and knowing why \
        is what stops them looking for a bug in their worker: \(page.summary)
        """)
        #expect(page.bytes == nil, "a page of bytes from a generation that was never written")
        #expect(page.bytesRetained == nil, """
        no byte count survives the owner. any number here was invented after the fact, \
        which is the failure this whole system exists to avoid.
        """)
        #expect(page.bytesRead == nil)
        #expect(page.end == nil, "nobody watched that channel end")
        #expect(page.state != "available", "and it is emphatically not an empty answer")
        #expect(canaryIsAbsent)
    }

    @Test func `the dispatch's own ending is still reconciled while its output is gone`() throws {
        // A lost transcript is not a lost outcome. The two planes are separate
        // by construction, and this is the run where that separation pays: the
        // caller still learns what became of the work.
        let pids = stage.path("outcome-pids")
        let environment = try stage.configured(
            stage.backend("outcome", running: try stage.script("outcome", """
            printf 'OUTPUT JOURNEY: about to be orphaned\\n'
            \(loiteringWorker(recording: pids))
            """)))

        let held = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "OUTPUT JOURNEY: lose the owner", "backend": "outcome",
                          "workspace": NSNull()]) },
            { replies in
                _ = processesRecorded(in: pids)
                return .call(id: 3, "dispatch_status", ["id": identifier(replies[2])])
            },
        ], environment: environment)
        let id = identifier(held[2])
        let orphans = processesRecorded(in: pids)
        defer { stopSurvivors(orphans) }

        let later = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                            environment: environment)
        let reconciled = try #require(later[2]).text
        #expect(reconciled.contains("state: cancelled"),
                "no worker outcome was observed, and `failed` would describe something nobody saw")
        #expect(reconciled.contains("diagnostic: owner-lost"))
    }

    @Test func `a generation that is gone from the disk is a loss, never an empty answer`() throws {
        // The other half of the same rule, and the one that outlives the crash:
        // an immutable generation is not an immortal one. Whatever removed it —
        // a purge, a quota, or somebody with a shell — the answer is that the
        // bytes were there and are not, rather than silence.
        let environment = try stage.configured(
            stage.backend("erased", running: try stage.script("erased", """
            printf 'OUTPUT JOURNEY: sealed and then taken away\\n'
            """)))

        let ran = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "OUTPUT JOURNEY: speak once", "backend": "erased",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
        ], environment: environment)
        let id = identifier(ran.replies[2])

        let sealed = try outputPage(from: environment, id: id, source: "stdout")
        #expect(sealed.state == "available", "there was a generation to remove: \(sealed.summary)")

        // Where the bytes live, by the design's own decision: under the records
        // root, beside the record, never inside a caller-supplied workspace.
        let generation = records.appendingPathComponent(id).appendingPathComponent("output")
        #expect(FileManager.default.fileExists(atPath: generation.path),
                "the sealed generation is not where the design says it lives: \(generation.path)")
        try? FileManager.default.removeItem(at: generation)

        let after = try outputPage(from: environment, id: id, source: "stdout")
        #expect(after.state != "available", "\(after.summary)")
        #expect(["unavailable", "purged"].contains(after.state ?? ""), "\(after.summary)")
        #expect(after.bytes == nil, "bytes from a generation that is no longer on the disk")
    }
}
//: @use-case:end dispatch.output.a_crash_before_the_seal_is_unavailable_not_empty
