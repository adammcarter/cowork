@testable import CoworkKit
import Foundation
import Testing

/// A CALLER THAT NO LONGER WANTS THE ANSWER, AND THE WORK THAT MUST NOT NOTICE.
///
/// This is not `dispatch_cancel`, which stops a worker and is an ending cowork
/// commits. It is the other cancellation entirely: the caller says it no longer
/// wants the answer to a call it made. The worker carries on, the record is
/// untouched, and the only thing that stops is cowork's own waiting.
///
/// **The property most likely to be got wrong is the one about the record**, and
/// it is pinned twice over — the decoded record and the bytes on disk — because
/// a wait that "tidied up after itself" on its way out would be a caller's
/// change of mind altering work it explicitly did not touch. ADR 019 clause 7
/// already says a wait's limit bounds the CALL and never the dispatch; giving up
/// early is the same sentence with a different clock.
///
/// The other half is that it stops AT ALL. A wait that ignored its caller's
/// abandonment would sit out its whole limit holding a slot for nobody, which is
/// the shipped behaviour this suite was written against: on the build before it,
/// the timing arm below takes the full two minutes.
@Suite
struct AWaitWhoseCallerHasGoneStopsAndDisturbsNothingTests {
    private let root: URL

    init() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("abandoned-wait-\(UUID().uuidString)")
    }

    /// A registry holding one dispatch whose worker is registered and running,
    /// so a wait on it genuinely has to wait.
    private func running(_ id: DispatchID) async throws -> Registry {
        let registry = Registry(records: try FileSystemDispatchRecords(root: root),
                                owner: Epoch(value: "epoch-abandoned"))
        try await registry.admit(DispatchRecord(id: id, backend: "b", task: "t", workspace: nil))
        guard case let .proceed(token, _) = await registry.authorizeLaunch(id),
              case .continue = await registry.registerSpawn(id, token: token) else {
            Issue.record("the fixture could not put a dispatch in flight")
            return registry
        }
        return registry
    }

    /// Every byte under this dispatch's own directory, keyed by file name.
    private func bytes(of id: DispatchID) throws -> [String: Data] {
        let directory = root.appendingPathComponent(id.value)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return Dictionary(uniqueKeysWithValues: names.compactMap { name in
            (try? Data(contentsOf: directory.appendingPathComponent(name)))
                .map { (name, $0) }
        })
    }

    @Test func `a wait whose caller has gone stops long before its limit`() async throws {
        let id = DispatchID(value: "d_ABANDONED")
        let registry = try await running(id)

        let started = ContinuousClock.now
        // TWO MINUTES, so the gap between the two behaviours is unmistakable
        // rather than a matter of scheduling. A wait that ignores its caller
        // returns at 120s; one that hears it returns in milliseconds.
        let waiting = Task { await registry.held(id, for: .seconds(120)) }
        // Long enough for the wait to have registered its continuation, short
        // enough that the whole test is nowhere near the limit.
        try await Task.sleep(for: .milliseconds(300))
        waiting.cancel()
        let held = await waiting.value
        let elapsed = ContinuousClock.now - started

        // A SIXTH of the limit. The property is "it stops rather than waiting
        // the limit out", and the failure mode takes the whole two minutes —
        // so twenty seconds is decisive while leaving room for a machine
        // running several test suites at once. Measured: at five seconds and
        // again at ten this arm passed alone in under a second and failed
        // inside a full parallel run, which is a test measuring the machine
        // rather than the code. The load-independent half of the property is
        // the expiry assertion below, and that is the one that cannot drift.
        #expect(elapsed < .seconds(20), """
        the wait went on after its caller had gone. Nothing is lost when that happens — the \
        dispatch is fine — but the call occupies a slot for a reader that will never read \
        it, until a limit nobody is waiting on runs out. \(elapsed)
        """)
        #expect(held.expiry == nil, """
        and it is NOT reported as a ceiling that ran out. The limit did not expire; the \
        caller left, which is a different thing learned and must not be dressed up as the \
        other.
        """)
    }

    @Test func `the dispatch, its record and its bytes are exactly as they were`()
        async throws
    {
        let id = DispatchID(value: "d_UNDISTURBED")
        let registry = try await running(id)
        let before = try await registry.record(id)
        let beforeBytes = try bytes(of: id)

        let waiting = Task { await registry.held(id, for: .seconds(30)) }
        try await Task.sleep(for: .milliseconds(300))
        waiting.cancel()
        _ = await waiting.value

        #expect(try await registry.record(id) == before, """
        the record changed while a caller was giving up on a wait. A wait bounds the CALL \
        and never the dispatch (ADR 019 clause 7), and abandoning one is the same sentence \
        with a different clock.
        """)
        #expect(try bytes(of: id) == beforeBytes, """
        and the bytes on disk changed, which is the same defect one layer down: a decoded \
        record that compares equal can still have been rewritten.
        """)
        #expect(await registry.isLive(id), """
        and cowork is still holding the worker. A caller changing its mind about an answer \
        must never be a way to orphan work.
        """)
        #expect(try await registry.record(id)?.state == .running, """
        and the dispatch is still running — no ending was invented for it.
        """)
    }

    @Test func `another wait on the same dispatch is unaffected and runs its own limit out`()
        async throws
    {
        let id = DispatchID(value: "d_NEIGHBOUR")
        let registry = try await running(id)

        // Two waits, one abandoned. The survivor asked for its own short limit
        // and is entitled to have it honoured: an abandonment that released
        // every waiter would end somebody else's call on a clock they never set.
        let abandoned = Task { await registry.held(id, for: .seconds(30)) }
        let survivor = Task { await registry.held(id, for: .milliseconds(700)) }
        try await Task.sleep(for: .milliseconds(200))
        abandoned.cancel()
        _ = await abandoned.value
        let held = await survivor.value

        #expect(held.expiry != nil, """
        the surviving wait was released by something other than its own ceiling. \
        Abandoning one caller's wait must not answer another's.
        """)
        #expect(held.record?.state == .running)
    }

    @Test func `a wait that was already over is not disturbed by a late abandonment`()
        async throws
    {
        // The other order: the dispatch settles, the wait returns with its
        // answer, and the caller's cancellation lands afterwards. It must change
        // nothing about the answer already given.
        let id = DispatchID(value: "d_TOO_LATE")
        let registry = try await running(id)

        let waiting = Task { await registry.held(id, for: .seconds(30)) }
        try await Task.sleep(for: .milliseconds(200))
        _ = await registry.claim(id, Verdict(state: .succeeded, strength: .declared))
        await registry.settleEvidence(id, output: nil, containment: .unchecked,
                                      sawEOF: .unknown)
        let held = await waiting.value
        waiting.cancel()

        #expect(held.record?.state == .succeeded, """
        the answer a settled wait already handed back is the answer. \(String(describing: held.record?.state))
        """)
        #expect(held.expiry == nil)
    }
}
