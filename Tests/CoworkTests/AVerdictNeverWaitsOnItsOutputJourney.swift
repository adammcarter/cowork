//: @use-case:dispatch.output.a_verdict_never_waits_on_its_output
import Foundation
import Testing

/// The journey for `dispatch.output.a_verdict_never_waits_on_its_output`.
///
/// A verdict that cannot SEE the bytes is only half the firewall. If the
/// lifecycle commits the terminal claim after capture sealing, then output
/// storage still decides whether and when a caller learns `succeeded` — the
/// dependency has moved from the value to the schedule, where it is harder to
/// see and just as damaging.
///
/// So the fixture is a seal that cannot possibly work: the place the generation
/// must be written is occupied by a file before the worker finishes. The worker
/// exits zero regardless, and the verdict has to be there, immediately, and the
/// same from a process that was not running when it was made.
@Suite
struct AVerdictNeverWaitsOnItsOutputJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    /// Occupy the path the sealed generation needs, with a plain file.
    ///
    /// Crude on purpose: it is the one storage failure a journey can stage
    /// without a fault-injection seam, it needs no privileges, and it leaves the
    /// record path itself perfectly writable — so what fails is the seal and
    /// nothing else.
    private func occupyTheGeneration(of id: String) -> Bool {
        FileManager.default.createFile(
            atPath: records.appendingPathComponent(id).appendingPathComponent("output").path,
            contents: Data("OUTPUT JOURNEY: not a generation directory".utf8),
            attributes: [.posixPermissions: 0o600])
    }

    private func stagedEnvironment(_ name: String) throws -> [String: String] {
        try stage.configured(stage.backend(name, running: try stage.script(name, """
        printf 'OUTPUT JOURNEY: this will never be sealed\\n'
        sleep 3
        exit 0
        """)))
    }

    @Test func `a worker that ended is succeeded even when nothing could be sealed`() throws {
        #expect(canaryIsAbsent)
        let environment = try stagedEnvironment("unsealable")
        let started = Date()

        let ran = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "OUTPUT JOURNEY: end while the seal fails",
                          "backend": "unsealable", "workspace": NSNull()]) },
            { replies in
                let id = identifier(replies[2])
                #expect(self.occupyTheGeneration(of: id), """
                the fixture did not take: nothing could occupy the generation path, so this \
                run staged no seal failure at all
                """)
                return .call(id: 3, "dispatch_wait", ["id": id, "timeout_seconds": 30])
            },
        ], environment: environment)

        let waited = try #require(ran.replies[3]).text
        #expect(waited.contains("state: succeeded"), """
        the worker exited zero. a seal that failed may change only the capture state — it \
        may never delay, erase or rewrite a committed verdict: \(waited.prefix(400))
        """)
        #expect(waited.contains("(exit_code_only)"))
        #expect(Date().timeIntervalSince(started) < 25,
                "and the answer did not wait on storage that has nothing to do with it")
        #expect(canaryIsAbsent)
    }

    @Test func `the verdict is identical from another process while the output is unavailable`()
        throws
    {
        let environment = try stagedEnvironment("unsealable_twice")
        let ran = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "OUTPUT JOURNEY: commit the outcome anyway",
                          "backend": "unsealable_twice", "workspace": NSNull()]) },
            { replies in
                let id = identifier(replies[2])
                #expect(self.occupyTheGeneration(of: id), "the fixture did not take")
                return .call(id: 3, "dispatch_wait", ["id": id, "timeout_seconds": 30])
            },
        ], environment: environment)
        let id = identifier(ran.replies[2])

        let later = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                            environment: environment)
        let status = try #require(later[2]).text
        #expect(status.contains("verdict: succeeded (exit_code_only)"), "\(status.prefix(400))")

        let page = try outputPage(from: environment, id: id, source: "stdout")
        #expect(page.state == "unavailable", "\(page.summary)")
        #expect(page.reason == "seal_failed", """
        a storage failure is its own fact, distinct from an owner that was lost and from a \
        generation somebody removed: \(page.summary)
        """)
    }
}
//: @use-case:end dispatch.output.a_verdict_never_waits_on_its_output
