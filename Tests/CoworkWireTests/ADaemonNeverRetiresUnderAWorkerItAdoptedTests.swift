@testable import CoworkKit
import CoworkWire
import Foundation
import Testing

/// The one place the two lanes' invariants meet, and could quietly cancel each
/// other out.
///
/// ```
///   the drain rule       a daemon never exits while a dispatch is live
///   detachment           a worker outlives the cowork that started it, and the
///                        next one adopts it
/// ```
///
/// **An adopted worker satisfies the second and is invisible to the first
/// unless somebody makes it visible.** `Attachments.liveDispatches` counts off
/// the registries attached to it, and a session's registry is not where an
/// adopted run may live — `Registry.shutdown` ends every dispatch its registry
/// holds when the session hangs up, which is right for the workers that session
/// started and fatal for one it merely adopted. So adopted runs live in a
/// registry the ground owns, and that registry has to be attached, or a daemon
/// retires out from under a worker that just survived one death.
@Suite
struct ADaemonNeverRetiresUnderAWorkerItAdoptedTests {
    private let root: URL
    private let records: FileSystemDispatchRecords

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("adopted-drain-\(UUID().uuidString)")
        records = try FileSystemDispatchRecords(root: root)
    }

    /// A registry holding one live dispatch, standing in for the ground's
    /// adopted registry with a worker still running in it.
    @discardableResult
    private func holdingOneLiveDispatch(
        _ id: DispatchID = DispatchID()
    ) async throws -> Registry {
        let registry = Registry(records: records, owner: Epoch.minted())
        try records.write(DispatchRecord(id: id, backend: "helper", task: "work",
                                          workspace: nil, attachment: .detached))
        // The AUTHORISATION is what takes the live slot the drain counts, and
        // it performs the `launching` transition itself. Reserving the slot any
        // other way would be this test inventing a liveness the registry does
        // not actually have.
        guard case .proceed = await registry.authorizeLaunch(id) else {
            Issue.record("the fixture never took a live slot, so it counts nothing")
            return registry
        }
        return registry
    }

    @Test func `a daemon with an adopted worker running may not leave`() async throws {
        let attachments = Attachments()
        let adopted = try await holdingOneLiveDispatch()
        await attachments.attach(adopted)
        await attachments.retire(because: "a newer cowork is installed")

        // RETIRING AND STILL HELD. Both halves matter: retiring alone would let
        // it leave, and a live dispatch alone is not a reason to leave either.
        #expect(await attachments.liveDispatches() == 1)
        #expect(await attachments.mayLeave() == false,
                "a daemon retired out from under a worker it had adopted")
    }

    @Test func `a registry nobody attached is a worker the drain cannot see`() async {
        // THE FAILURE THIS SUITE EXISTS FOR, stated as its own test rather than
        // left implicit: an adopted registry that is never attached counts zero,
        // and a retiring daemon leaves immediately. That is what `Ground.adopt`
        // attaching is buying, and it is invisible from the count alone.
        let attachments = Attachments()
        await attachments.retire(because: "a newer cowork is installed")
        #expect(await attachments.liveDispatches() == 0)
        #expect(await attachments.mayLeave() == true)
    }

    @Test func `the daemon may leave once the adopted work is done`() async throws {
        // The other side of the same rule: attaching for ever would mean a
        // daemon that adopted one worker could never exit again, so the
        // observer detaches when the work it took on is finished.
        let attachments = Attachments()
        let adopted = try await holdingOneLiveDispatch()
        await attachments.attach(adopted)
        await attachments.retire(because: "a newer cowork is installed")
        #expect(await attachments.mayLeave() == false)

        await attachments.detach(adopted)
        #expect(await attachments.mayLeave() == true,
                "a daemon could not leave after the work it adopted had finished")
    }

    @Test func `a session's own registry is not where an adopted worker may live`()
        async throws {
        // WHY THE GROUND OWNS IT, pinned rather than only argued in a comment.
        // A session hanging up ends every dispatch its registry holds — which is
        // exactly what a server dying with its session has always meant — so an
        // adopted worker placed there would be killed by the very session that
        // adopted it leaving.
        let id = DispatchID()
        let session = try await holdingOneLiveDispatch(id)
        #expect(await session.liveCount == 1)
        await session.shutdown()
        // THE RECORD, not the slot. What matters is that the session's hangup
        // ENDED the work — a slot released a turn later is bookkeeping, and a
        // dispatch driven to a terminal state is the thing that would have
        // killed an adopted worker.
        let ended = try #require(try records.record(id))
        #expect(ended.state.isTerminal, """
            a session's shutdown left its dispatch unfinished, so the argument for a \
            separate adopted registry no longer holds and this needs revisiting
            """)
    }
}
