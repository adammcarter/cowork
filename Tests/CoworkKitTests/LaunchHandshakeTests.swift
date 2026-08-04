@testable import CoworkKit
import Foundation
import Testing

/// The window between deciding to launch and knowing what was launched.
///
/// `queued` means no worker holds task content. A CLI backend takes its task in
/// argv, so the task is delivered BY the spawn — which leaves a moment where a
/// real process holds it while the record still says nobody does. `launching`
/// names that moment, and it means launch UNCERTAINTY rather than progress.
///
/// The honest contract, and the reason an earlier version of this was withdrawn:
/// a cancellation that commits BEFORE the launch is authorised prevents the
/// spawn. One that arrives after may race it, and registration is where that
/// race is settled. Actor isolation cannot order a resumed launch continuation
/// behind a message sent later, so "the spawn never happens once `launching`
/// commits" is not a promise anything here can keep.
@Suite
struct LaunchHandshakeTests {
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("handshake-\(UUID().uuidString)")
    }

    private func registry(flushingDirectory: FlushOutcome = .succeeding) throws -> Registry {
        Registry(records: try FileSystemDispatchRecords(root: root,
                                                        flushingDirectory: flushingDirectory),
                 owner: Epoch(value: "epoch-ours"))
    }

    private func admitted(_ registry: Registry,
                          _ id: DispatchID = DispatchID(value: "d_LAUNCH")) async throws -> DispatchID {
        try await registry.admit(DispatchRecord(id: id, backend: "b", task: "t", workspace: nil))
        return id
    }

    // MARK: The state that describes the window

    @Test func `authorising a launch says so on the record, before any spawn`() async throws {
        // Without a durable `launching`, there are only two orderings and both
        // lie: persist `running` before the spawn and status reports a worker
        // that does not exist; persist it after and status reports `queued`
        // while a process already holds the task.
        let registry = try registry()
        let id = try await admitted(registry)

        guard case .proceed = await registry.authorizeLaunch(id) else {
            Issue.record("a queued dispatch was not authorised"); return
        }

        #expect(try await registry.record(id)?.state == .launching)
    }

    @Test func `a cancellation that wins first prevents the launch`() async throws {
        // The half of the contract that CAN be kept. Once an ending is durably
        // committed, authorisation is refused permanently — and for an argv
        // backend that matters absolutely, because spawning is disclosure and
        // no later kill takes it back.
        let registry = try registry()
        let id = try await admitted(registry)
        _ = await registry.claim(id, Verdict(state: .cancelled, strength: .exitCodeOnly))

        let authorisation = await registry.authorizeLaunch(id)

        guard case let .terminal(ending) = authorisation else {
            Issue.record("a cancelled dispatch was authorised to launch: \(authorisation)"); return
        }
        #expect(ending == .cancelled)
    }

    @Test func `an ending that wins during the spawn is obeyed at registration`() async throws {
        // The other half, stated honestly. The spawn may already have happened —
        // that race cannot be closed from here — so registration is where the
        // ending is learned, and the guardian must contain BEFORE any further
        // parent-side work.
        let registry = try registry()
        let id = try await admitted(registry)
        guard case let .proceed(token, _) = await registry.authorizeLaunch(id) else {
            Issue.record("not authorised"); return
        }

        // The claim lands while the guardian is inside `posix_spawn`.
        _ = await registry.claim(id, Verdict(state: .cancelled, strength: .exitCodeOnly))

        let registration = await registry.registerSpawn(id, token: token)

        guard case let .terminateBecause(ending) = registration else {
            Issue.record("a spawn that raced a cancellation was told to continue: \(registration)")
            return
        }
        #expect(ending == .cancelled)
    }

    // MARK: Persistence failures have somewhere to go

    @Test func `a launch that could not be recorded does not spawn`() async throws {
        // Proceeding here would run a worker on an authorisation nobody wrote
        // down: nothing could later account for it, and a restart would find a
        // queued record with a process already holding its task.
        let registry = Registry(records: RefusingStore(), owner: Epoch(value: "epoch-ours"))

        let authorisation = await registry.authorizeLaunch(DispatchID(value: "d_NOWHERE"))

        guard case .persistenceFault = authorisation else {
            Issue.record("an unrecordable launch was authorised: \(authorisation)"); return
        }
    }

    @Test func `an authorisation that could not be flushed is refused, not carried`() async throws {
        // REVERSED on 2026-08-04, and the old reasoning is kept here because it
        // was not silly: the record is renamed into place, so a reader already
        // sees `launching`, and refusing strands a visible state. That is an
        // argument about visibility and it is sound as far as it goes.
        //
        // What it missed is that authorising a launch is the most irreversible
        // thing cowork does — for an argv backend the spawn IS the disclosure of
        // the task — and it was being allowed to rest on the weakest evidence
        // the store holds: a record the disk said it could not keep. A stranded
        // `launching` is recoverable; a disclosed task is not.
        //
        // The full reasoning, and the contrast with an ENDING, is in
        // `DurableBeforeDisclosureTests`.
        let registry = try registry(flushingDirectory: .failing)
        let id = try await admitted(registry)

        let authorisation = await registry.authorizeLaunch(id)

        guard case .persistenceFault = authorisation else {
            Issue.record("a task was authorised for disclosure on an unflushed record: \(authorisation)")
            return
        }
    }

    // MARK: The slot exists before anything can miss it

    @Test func `a worker that finishes instantly was still recorded as live`() async throws {
        // Reserve the slot after the first await and an immediate-exit worker
        // can run, finish, and unregister before it is ever recorded — after
        // which the registry holds a slot for a dispatch that is already over,
        // and shutdown counts a worker nobody can command.
        let registry = try registry()
        let id = try await admitted(registry)
        guard case let .proceed(token, _) = await registry.authorizeLaunch(id) else {
            Issue.record("not authorised"); return
        }

        #expect(await registry.isLive(id), "reserved at authorisation, not at registration")

        _ = await registry.registerSpawn(id, token: token)
        _ = await registry.claim(id, Verdict(state: .succeeded, strength: .exitCodeOnly))
        await registry.settleEvidence(id, output: nil, containment: .unchecked, sawEOF: .yes)

        #expect(!(await registry.isLive(id)), "and released once it is genuinely over")
    }

    @Test func `a registration nobody authorised is refused`() async throws {
        // The token is what ties a spawn to the authorisation that permitted
        // it. Without the check, a stale guardian from an earlier attempt could
        // register itself over a slot it no longer owns.
        let registry = try registry()
        let id = try await admitted(registry)
        guard case .proceed = await registry.authorizeLaunch(id) else {
            Issue.record("not authorised"); return
        }

        let registration = await registry.registerSpawn(id, token: LaunchToken(value: "not-ours"))

        guard case .containBecauseRegistrationFailed = registration else {
            Issue.record("a forged token was accepted: \(registration)"); return
        }
    }
}
