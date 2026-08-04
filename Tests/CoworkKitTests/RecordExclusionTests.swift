@testable import CoworkKit
import Foundation
import Testing

/// Whether one ending can be won twice.
///
/// The build serialises record writes with an `NSLock`, which is a lock on one
/// INSTANCE. Several cowork servers run over one record root — that is the
/// stdio topology, and ADR 029's own measurement of it — so two of them can
/// read the same generation, both install the next, and both be told they won.
/// Atomic rename stops a torn file; it does not stop two successful claims, and
/// ADR 018 clause 5's exactly-one-ending rule does not currently hold.
///
/// Proving that needs a genuinely separate process, so these tests hold the
/// advisory lock from `python3` and watch what a store does about it. Two Swift
/// tasks against one store would only re-prove the `NSLock`.
//: @use-case:dispatch.durability.two_processes_over_one_record_still_produce_one_ending
@Suite
struct RecordExclusionTests {
    private let root: URL
    private let id = DispatchID(value: "d_EXCLUSION")

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("exclusion-\(UUID().uuidString)")
    }

    /// A separate process holding an exclusive advisory lock on the dispatch's
    /// lock file, released only when `release` appears.
    ///
    /// Its own process on purpose: an advisory lock taken twice within one
    /// process may be granted, so an in-process stand-in would report success
    /// where a second cowork server would be refused.
    private final class ForeignHolder {
        let release: URL
        private let process = Process()

        init(lockFile: URL, release: URL, holding held: URL) throws {
            self.release = release
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = ["-c", """
                import fcntl, os, time, sys
                fd = os.open(sys.argv[1], os.O_CREAT | os.O_RDWR, 0o600)
                fcntl.flock(fd, fcntl.LOCK_EX)
                open(sys.argv[2], 'w').write('held')
                while not os.path.exists(sys.argv[3]):
                    time.sleep(0.02)
                fcntl.flock(fd, fcntl.LOCK_UN)
                """, lockFile.path, held.path, release.path]
            try process.run()
        }

        func letGo() { try? "go".write(to: release, atomically: true, encoding: .utf8) }
        func waitUntilFinished() { process.waitUntilExit() }
    }

    private func seeded(_ store: FileSystemDispatchRecords) throws {
        _ = try store.write(DispatchRecord(id: id, backend: "b", task: "t", workspace: nil))
        _ = try store.start(id)
    }

    /// Settle on another thread and report whether it finished within `patience`.
    private func settles(_ store: FileSystemDispatchRecords,
                         within patience: Duration) -> Bool {
        let done = DispatchSemaphore(value: 0)
        Thread {
            _ = try? store.settle(self.id, as: Verdict(state: .cancelled, strength: .exitCodeOnly),
                                  with: nil)
            done.signal()
        }.start()
        return done.wait(timeout: .now() + .milliseconds(patience.milliseconds)) == .success
    }

    @Test func `a second process cannot claim while the first holds the record`() throws {
        // The positive assertion, which is the whole point. Round 5: merely
        // starting two claimants proves nothing, because the scheduler may let
        // one finish before the other begins. So the foreign holder is still
        // holding when the claim is attempted, and the claim must WAIT.
        let store = try FileSystemDispatchRecords(root: root)
        try seeded(store)
        let held = root.appendingPathComponent("held")
        let release = root.appendingPathComponent("release")
        let holder = try ForeignHolder(lockFile: store.lockFile(of: id),
                                       release: release, holding: held)
        defer { holder.letGo(); holder.waitUntilFinished() }

        while !FileManager.default.fileExists(atPath: held.path) { usleep(20_000) }

        #expect(!settles(store, within: .milliseconds(600)),
                "another process holds this record; the claim may not proceed")

        // Released — and what has to be shown now is that the WAITING claim
        // went through, not merely that a later call returned. Calling `settles`
        // again would prove neither: the blocked thread wins the lock first and
        // the second call comes back refused as already terminal, which `try?`
        // swallows into something indistinguishable from success. So read the
        // record instead. It is `cancelled` only if the claim that waited
        // eventually made it.
        holder.letGo()
        holder.waitUntilFinished()

        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline,
              (try? store.record(id))??.state != .cancelled { usleep(20_000) }
        #expect(try store.record(id)?.state == .cancelled,
                "the claim that waited for the lock went through once it was free")
    }

    @Test func `without the lock both claimants would win`() throws {
        // The control. Without it the test above could be passing for some
        // unrelated reason — a slow filesystem, a sleep somewhere — rather than
        // because exclusion works. This runs the identical scenario against a
        // store that deliberately takes no advisory lock, which is the build as
        // it stands today, and shows the claim sailing straight through while
        // another process holds the record.
        let unlocked = try FileSystemDispatchRecords(root: root, locking: .none)
        try seeded(unlocked)
        let held = root.appendingPathComponent("held")
        let release = root.appendingPathComponent("release")
        let holder = try ForeignHolder(lockFile: unlocked.lockFile(of: id),
                                       release: release, holding: held)
        defer { holder.letGo(); holder.waitUntilFinished() }

        while !FileManager.default.fileExists(atPath: held.path) { usleep(20_000) }

        #expect(settles(unlocked, within: .seconds(3)),
                "this is the defect: the claim proceeds while another process holds the record")
    }

    @Test func `the lock survives the record being replaced under it`() throws {
        // Why the lock is on its own file. `replaceItemAt` gives `record.json` a
        // NEW inode, so a lock taken on that path stays attached to the old one
        // — after the very first write, two claimants would be locking different
        // files and both would win. `record.lock` is created once and never
        // replaced, so it stays the same inode for the dispatch's whole life.
        let store = try FileSystemDispatchRecords(root: root)
        try seeded(store)
        let before = try identity(of: store.lockFile(of: id))

        _ = try store.settle(id, as: Verdict(state: .cancelled, strength: .exitCodeOnly), with: nil)

        #expect(try identity(of: store.lockFile(of: id)) == before,
                "the same inode a moment ago and now, or exclusion means nothing")
    }

    private func identity(of url: URL) throws -> UInt64 {
        var status = stat()
        guard stat(url.path, &status) == 0 else {
            throw DispatchRecordFault.cannotRead("no lock file at \(url.path)")
        }
        return UInt64(status.st_ino)
    }
}

private extension Duration {
    var milliseconds: Int { Int(components.seconds * 1000 + components.attoseconds / 1_000_000_000_000_000) }
}
//: @use-case:end dispatch.durability.two_processes_over_one_record_still_produce_one_ending
