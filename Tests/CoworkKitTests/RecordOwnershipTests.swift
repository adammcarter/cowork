@testable import CoworkKit
import Foundation
import Testing

/// Who is allowed to decide a record's ending.
///
/// Several cowork processes run over one record root. An epoch written on a
/// record names the process that wrote it, and that is all it does — it does
/// not prove that process is gone. Reconciling on that evidence alone is how a
/// starting server settles another live server's running dispatches, and how a
/// foreign process wins a cancellation it holds no guardian to carry out.
///
/// So ownership is a LEASE: an exclusive advisory lock held for the owner's
/// whole life. Acquisition is the liveness proof — a probe that acquires and
/// releases proves nothing, because the owner may return the moment after.
//: @use-case:dispatch.lifecycle.a_dispatch_whose_owner_disappeared_ends_cancelled_rather_than_failed
@Suite
struct RecordOwnershipTests {
    private let root: URL
    private let id = DispatchID(value: "d_OWNED")

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ownership-\(UUID().uuidString)")
    }

    /// Another cowork process, holding its epoch lease and nothing else.
    ///
    /// A real process, because an advisory lock taken twice within one process
    /// may be granted — an in-process stand-in would report a takeover as
    /// possible where a second server would be refused.
    private final class ForeignOwner {
        private let process = Process()
        private let release: URL

        init(leaseFile: URL, release: URL, holding held: URL) throws {
            self.release = release
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = ["-c", """
                import fcntl, os, time, sys
                fd = os.open(sys.argv[1], os.O_CREAT | os.O_RDWR, 0o600)
                fcntl.flock(fd, fcntl.LOCK_EX)
                open(sys.argv[2], 'w').write('held')
                while not os.path.exists(sys.argv[3]):
                    time.sleep(0.02)
                """, leaseFile.path, held.path, release.path]
            try process.run()
        }

        func die() {
            try? "go".write(to: release, atomically: true, encoding: .utf8)
            process.waitUntilExit()
        }
    }

    private func seededByAForeignOwner(_ store: FileSystemDispatchRecords,
                                       epoch: Epoch) throws {
        _ = try store.write(DispatchRecord(id: id, backend: "b", task: "t", workspace: nil),
                            owner: epoch)
        _ = try store.start(id, owner: epoch)
    }

    // MARK: A live owner's record is nobody else's to end

    @Test func `a record whose owner is alive is refused by name`() throws {
        // The break this closes: without it, a second server sees a record it
        // did not write, decides the writer is gone because the epoch differs,
        // and settles a dispatch whose worker is running fine.
        let theirs = Epoch(value: "epoch-theirs")
        let store = try FileSystemDispatchRecords(root: root)
        try seededByAForeignOwner(store, epoch: theirs)

        let held = root.appendingPathComponent("held")
        let owner = try ForeignOwner(leaseFile: store.leaseFile(of: theirs),
                                     release: root.appendingPathComponent("release"),
                                     holding: held)
        defer { owner.die() }
        while !FileManager.default.fileExists(atPath: held.path) { usleep(20_000) }

        let ours = try Ownership(root: root, epoch: Epoch(value: "epoch-ours"))

        #expect(throws: RecordOwnershipRefusal.ownedElsewhere(id, by: theirs)) {
            try ours.reconcile(id, in: store)
        }
        #expect(try store.record(id)?.state == .running,
                "and the record is untouched — refused means refused, not attempted")
    }

    @Test func `status still reads a record owned elsewhere`() throws {
        // Reading is not authority. Refusing a status read would make another
        // server's work invisible rather than merely unmanageable, and cowork
        // would be less truthful for it, not more.
        let theirs = Epoch(value: "epoch-theirs")
        let store = try FileSystemDispatchRecords(root: root)
        try seededByAForeignOwner(store, epoch: theirs)

        let held = root.appendingPathComponent("held")
        let owner = try ForeignOwner(leaseFile: store.leaseFile(of: theirs),
                                     release: root.appendingPathComponent("release"),
                                     holding: held)
        defer { owner.die() }
        while !FileManager.default.fileExists(atPath: held.path) { usleep(20_000) }

        #expect(try store.record(id)?.state == .running)
    }

    // MARK: Once the owner is gone

    @Test func `a dead owner's record is reconciled, and only then`() throws {
        // The two halves have to be one test, or the first proves only that
        // something refused and the second only that something eventually
        // wrote. What matters is that the SAME record flips exactly when the
        // lease becomes acquirable, and not before.
        let theirs = Epoch(value: "epoch-theirs")
        let store = try FileSystemDispatchRecords(root: root)
        try seededByAForeignOwner(store, epoch: theirs)

        let held = root.appendingPathComponent("held")
        let owner = try ForeignOwner(leaseFile: store.leaseFile(of: theirs),
                                     release: root.appendingPathComponent("release"),
                                     holding: held)
        while !FileManager.default.fileExists(atPath: held.path) { usleep(20_000) }

        let ours = try Ownership(root: root, epoch: Epoch(value: "epoch-ours"))
        #expect(throws: (any Error).self) { try ours.reconcile(id, in: store) }

        owner.die()
        try ours.reconcile(id, in: store)

        let after = try store.record(id)
        // `cancelled`, never `failed`. ADR 018 clause 16: `failed` describes
        // what a worker or a launch did, and owner loss is an orchestrator
        // event — no worker outcome was observed at all.
        #expect(after?.state == .cancelled)
        #expect(after?.verdict?.diagnostics.contains("owner-lost") == true)
        // And it says what it never checked, rather than implying it did.
        #expect(after?.containment == .unchecked)
        #expect(after?.sawEOF == .unknown)
    }

    @Test func `a terminal record whose evidence never settled is reconciled too`() throws {
        // The one a startup-only, live-records-only sweep would miss forever.
        // Its ending won, then the owner died before the transcript, the EOF
        // state and the containment result could be written — so `wait` would
        // hang on settlement that is never coming.
        let theirs = Epoch(value: "epoch-theirs")
        let store = try FileSystemDispatchRecords(root: root)
        try seededByAForeignOwner(store, epoch: theirs)
        _ = try store.settle(id, as: Verdict(state: .succeeded, strength: .exitCodeOnly),
                             with: nil, owner: theirs)

        let ours = try Ownership(root: root, epoch: Epoch(value: "epoch-ours"))
        try ours.reconcile(id, in: store)

        let after = try store.record(id)
        #expect(after?.state == .succeeded, "the ending that won is not revisited")
        #expect(after?.settlement != .pending, "but its settlement no longer waits for a dead owner")
        #expect(after?.containment == .unchecked)
    }

    // MARK: The order that stops it deadlocking

    @Test func `the lease is taken before the record, never after`() throws {
        // Reversed, this deadlocks: we would hold the dispatch lock waiting for
        // their lease while they hold the lease waiting for the dispatch lock.
        // The order is the fix, so the order is what is asserted.
        let theirs = Epoch(value: "epoch-theirs")
        let store = try FileSystemDispatchRecords(root: root, recordingLockOrder: true)
        try seededByAForeignOwner(store, epoch: theirs)

        let ours = try Ownership(root: root, epoch: Epoch(value: "epoch-ours"))
        try ours.reconcile(id, in: store)

        #expect(store.lockOrder.first == .lease(theirs),
                "a foreign lease first, or the reconciliation can wedge against its own owner")
        #expect(store.lockOrder.contains(.dispatch(id)))
    }
}
//: @use-case:end dispatch.lifecycle.a_dispatch_whose_owner_disappeared_ends_cancelled_rather_than_failed
