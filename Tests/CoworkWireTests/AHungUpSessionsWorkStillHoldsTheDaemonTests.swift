import CoworkKit
@testable import CoworkWire
import Foundation
import Testing

/// **A SESSION'S REGISTRY IS THE SESSION'S, not the connection's.**
///
/// A daemon never exits while a dispatch is live. That rule was kept, before
/// this change, by an accident nobody had noticed: a hangup shut the session's
/// registry down, so its workers were never live when the drain asked. Now they
/// stay — which is the whole point — and the drain has to go on counting them.
///
/// A hung-up session's worker not counting is the quiet way this change kills
/// work. Nothing looks wrong: the worker survives its own session, and then a
/// daemon asked to retire finds nothing live and exits out from under it.
@Suite
struct AHungUpSessionsWorkStillHoldsTheDaemonTests {

    @Test func `a session that hangs up with work running still holds the daemon`() async throws {
        let attachments = Attachments()
        let sessions = SessionRegistries()
        let registry = try await taking("s_one", sessions, attachments)
        _ = try await liveDispatch(on: registry)

        // THE HANGUP. The connection goes; the work does not.
        await sessions.release("s_one", attachedTo: attachments)
        await attachments.retire(because: "a newer cowork is installed")

        #expect(await attachments.liveDispatches() == 1, """
            a worker orphaned by a hangup stopped being counted, so a daemon asked to retire \
            would exit out from under work that is still running
            """)
        #expect(await attachments.mayLeave() == false, """
            the daemon was allowed to leave while a hung-up session's worker was still running
            """)
    }

    @Test func `the daemon may leave once the hung-up session's work is over`() async throws {
        let attachments = Attachments()
        let sessions = SessionRegistries()
        let registry = try await taking("s_one", sessions, attachments)
        let id = try await liveDispatch(on: registry)
        await sessions.release("s_one", attachedTo: attachments)
        await attachments.retire(because: "a newer cowork is installed")
        #expect(await attachments.mayLeave() == false)

        // The work ends, through the ordinary door: the ending is claimed and
        // the slot given up because the dispatch has genuinely settled. Nothing
        // is attached to notice it, so the sweep is what lets the registry go —
        // without it a daemon that ever served a session could never retire.
        await registry.observedLaunchFailure(id, because: "the worker finished")
        #expect(await registry.liveCount == 0, "the fixture did not actually end the work")
        await sessions.reapDrained(attachedTo: attachments)

        #expect(await attachments.mayLeave(), """
            a drained registry with no connection went on holding the drain open, so the daemon \
            can never leave
            """)
        #expect(await sessions.count == 0, "the drained session's registry was never dropped")
    }

    /// A registry with LIVE work and no connection is exactly the state this
    /// change exists to allow. Reaping it would detach a running worker from the
    /// drain and leave nothing able to stop it.
    @Test func `a hung-up session with live work is never reaped`() async throws {
        let attachments = Attachments()
        let sessions = SessionRegistries()
        let registry = try await taking("s_one", sessions, attachments)
        _ = try await liveDispatch(on: registry)
        await sessions.release("s_one", attachedTo: attachments)

        await sessions.reapDrained(attachedTo: attachments)

        #expect(await sessions.count == 1, "a session's live work was dropped from the daemon")
        #expect(await attachments.liveDispatches() == 1)
    }

    // MARK: Finding the same registry again

    @Test func `the same session reconnecting is handed the registry holding its work`()
        async throws {
        let attachments = Attachments()
        let sessions = SessionRegistries()
        let first = try await taking("s_one", sessions, attachments)
        let id = try await liveDispatch(on: first)
        await sessions.release("s_one", attachedTo: attachments)

        let again = try await taking("s_one", sessions, attachments)

        #expect(again === first, """
            a reconnecting session was handed a NEW registry, so it holds none of its own \
            guardians and none of its own waiters — it could see its work and never wait on it
            """)
        #expect(await again.isLive(id), "the reconnected session's registry has lost its work")
    }

    @Test func `two sessions never share a registry`() async throws {
        let attachments = Attachments()
        let sessions = SessionRegistries()
        let one = try await taking("s_one", sessions, attachments)
        let other = try await taking("s_other", sessions, attachments)

        #expect(one !== other, "two sessions were handed one registry")
        let id = try await liveDispatch(on: one)
        #expect(await other.isLive(id) == false,
                "one session's registry is holding another session's work")
    }

    /// A client that reconnects before the old connection's hangup has been
    /// noticed holds the registry twice, and the late hangup must not drop it.
    /// A flag rather than a count is how that goes wrong.
    @Test func `a late hangup does not drop a registry the new connection is using`()
        async throws {
        let attachments = Attachments()
        let sessions = SessionRegistries()
        let registry = try await taking("s_one", sessions, attachments)
        // The reconnect lands FIRST, while the old connection is still held.
        _ = try await taking("s_one", sessions, attachments)

        // Then the old connection's hangup arrives, on a registry with nothing
        // live — the case where reaping is otherwise correct.
        await sessions.release("s_one", attachedTo: attachments)

        #expect(await sessions.count == 1, """
            a late hangup dropped the registry its session's live connection was using
            """)
        let again = try await taking("s_one", sessions, attachments)
        #expect(again === registry)
    }

    /// The departure that really does end everything.
    @Test func `the daemon leaving shuts down every session it holds`() async throws {
        let attachments = Attachments()
        let sessions = SessionRegistries()
        let one = try await taking("s_one", sessions, attachments)
        let other = try await taking("s_other", sessions, attachments)
        let hungUp = try await liveDispatch(on: one)
        let attached = try await liveDispatch(on: other)
        // The hung-up session is the one a careless fix forgets: nobody is
        // holding its registry, and it is still full of live work.
        await sessions.release("s_one", attachedTo: attachments)

        await sessions.shutdownEverything()

        // ENDED, and the record is what says so. The ending is claimed before
        // anything is signalled, so it is on the record whether or not a
        // guardian was there to contain — which is exactly what a caller reads
        // back after the daemon has gone.
        #expect(try await one.record(hungUp)?.state.isTerminal == true, """
            a hung-up session's work survived the daemon leaving, with its record still saying \
            nobody had ended it
            """)
        #expect(try await other.record(attached)?.state.isTerminal == true,
                "an attached session's work survived the daemon leaving")
        #expect(await sessions.count == 0)
    }

    // MARK: The stage

    private static let litter = Litter(prefix: "cw-hangup-")

    private func taking(_ session: String, _ sessions: SessionRegistries,
                        _ attachments: Attachments) async throws -> Registry {
        let root = URL(fileURLWithPath: "/tmp/cw-hangup-\(getpid())-\(Self.litter.next())")
        Self.litter.keep(root)
        let records = try FileSystemDispatchRecords(root: root)
        return await sessions.take(session, attachedTo: attachments) {
            Registry(records: records, owner: .minted(), outputRoot: root,
                     sealedCeiling: 1 << 20, sealedAge: 3600)
        }
    }

    /// One dispatch LIVE — admitted and authorised, which is the state a
    /// dispatch is in from the moment a worker may exist for it, and exactly
    /// what the drain counts.
    private func liveDispatch(on registry: Registry) async throws -> DispatchID {
        let id = try await registry.admit(DispatchRecord(
            id: DispatchID(value: "d_\(UUID().uuidString.prefix(8))"),
            backend: "slow", task: "run for a while",
            workspace: nil, intent: "Hold the daemon"))
        _ = await registry.authorizeLaunch(id)
        return id
    }
}
