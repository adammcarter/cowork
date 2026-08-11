// `@testable` only to mint DispatchIDs, which is internal on purpose.
@testable import CoworkKit
import Dispatch
import Foundation
import Testing

/// The store that outlives the process.
///
/// It must keep every promise the in-memory one keeps — the first ending wins,
/// nothing is overwritten — and add the one that matters when the machine dies
/// mid-flight: what a caller was told, a reader can still find. ADR 021.
@Suite
struct FileSystemDispatchRecordsTests {
    private let root: URL
    private let store: FileSystemDispatchRecords

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("records-\(UUID().uuidString)")
        store = try FileSystemDispatchRecords(root: root)
    }

    /// Written AND handed over — see the note in DispatchRecordsTests.
    private func running(
        _ id: DispatchID = DispatchID(),
        into store: FileSystemDispatchRecords? = nil
    ) throws -> DispatchID {
        let id = try write(id, into: store)
        try (store ?? self.store).start(id)
        return id
    }

    private func write(
        _ id: DispatchID = DispatchID(),
        into store: FileSystemDispatchRecords? = nil
    ) throws -> DispatchID {
        try (store ?? self.store).write(
            DispatchRecord(id: id, backend: "helper", task: "work", workspace: nil))
        return id
    }

    private let succeeded = Verdict(state: .succeeded, strength: .exitCodeOnly)
    private let failed = Verdict(state: .failed, diagnostics: ["cli.exit", "exit=1"],
                                 strength: .exitCodeOnly)

    // MARK: It survives the process that wrote it — ADR 021 clause 1

    @Test func `a record written by one store is read by another`() throws {
        let id = try write()

        // A second store over the same root is this test's stand-in for a
        // second process: it shares nothing but the filesystem.
        let reader = try FileSystemDispatchRecords(root: root)

        #expect(try reader.record(id)?.state == .queued)
    }

    @Test func `an ending settled by one store is seen by another`() throws {
        let id = try write()
        try store.settle(id, as: failed)

        let reader = try FileSystemDispatchRecords(root: root)

        let settled = try #require(try reader.record(id))
        #expect(settled.state == .failed)
        #expect(settled.verdict == failed, "the diagnostics and strength cross too")
    }

    @Test func `a clean containment survives the crossing`() throws {
        // ARRIVAL-GREEN GUARD (R7): the store must carry `clean` the moment
        // the vocabulary has it, or the verifier's one new answer dies at the
        // first write. Old-build skew is accepted and documented instead of
        // tested — an old binary reading this record refuses the unknown word,
        // which is the strict decoder saying less rather than lying.
        let id = try running()
        try store.settle(id, as: succeeded)
        let settled = try #require(try store.record(id))
        try store.settleEvidence(id, expecting: settled.generation, output: nil,
                                 containment: .clean, sawEOF: .yes)

        let reader = try FileSystemDispatchRecords(root: root)

        #expect(try reader.record(id)?.containment == .clean,
                "earned once, readable by every process after")
    }

    @Test func `everything the record knew survives the crossing`() throws {
        let id = DispatchID()
        let grant = ResolvedWorkspace(path: "/canonical/granted",
                                      identity: FileIdentity(device: 7, inode: 99))
        try store.write(DispatchRecord(id: id, backend: "opencode", task: "the task, verbatim",
                                       workspace: grant))

        let reader = try FileSystemDispatchRecords(root: root)

        let read = try #require(try reader.record(id))
        #expect(read.backend == "opencode")
        #expect(read.task == "the task, verbatim")
        #expect(read.workspace == grant)
    }

    // MARK: Reserved exclusively — ADR 021 clause 3

    @Test func `writing reserves the dispatch's own directory`() throws {
        let id = try write()

        var isDirectory: ObjCBool = false
        let reserved = root.appendingPathComponent(id.value)
        #expect(FileManager.default.fileExists(atPath: reserved.path, isDirectory: &isDirectory))
        #expect(isDirectory.boolValue, "one directory per dispatch, its own")
    }

    @Test func `an identifier already on disk is refused, never adopted`() throws {
        let id = try running()
        try store.settle(id, as: succeeded)

        // A fresh store, so nothing in memory could be doing the refusing.
        let other = try FileSystemDispatchRecords(root: root)

        #expect(throws: DispatchRecordRefusal.identifierAlreadyUsed(id)) {
            try other.write(DispatchRecord(id: id, backend: "helper", task: "again",
                                           workspace: nil))
        }
        #expect(try other.record(id)?.state == .succeeded,
                "an existing directory is never adopted as a new dispatch")
    }

    // MARK: Durable before it is visible — ADR 021 clauses 4 and 6

    @Test func `a reader never sees a half-written record`() throws {
        // The reader is a SECOND store over the same root: it shares no lock
        // with the writer, exactly like the separate process this durability
        // exists for. A reader inside the same store would be serialised
        // behind the write and could never observe anything.
        //
        // What this is worth, measured. Replacing the staged write + rename
        // with a plain in-place write survives BOTH versions of this test:
        // a record is a few hundred bytes, one write syscall, and small writes
        // do not tear in practice. So this pins that concurrent readers see
        // consistent records, and NOT that the write is atomic.
        //
        // The rename earns its place against the case no unit test reaches: a
        // process that dies mid-write leaves the destination untouched rather
        // than truncated. That is construction, not coverage — and it is why
        // the staging file exists even though nothing here can fail without it.
        let reader = try FileSystemDispatchRecords(root: root)
        let ids = try (0..<300).map { _ in try write() }
        let faults = SettleCounter()

        DispatchQueue.concurrentPerform(iterations: 2) { side in
            for id in ids {
                if side == 0 {
                    try? store.settle(id, as: succeeded)
                } else {
                    do {
                        // Whole old record or whole new one. Never half of
                        // either, and never a task that lost its bytes.
                        if let record = try reader.record(id) {
                            if record.task != "work" { faults.increment() }
                        }
                    } catch {
                        faults.increment()
                    }
                }
            }
        }

        #expect(faults.value == 0, "a torn record would surface as a decode fault or a lost task")
    }

    @Test func `the store creates its root when it is not there`() throws {
        let absent = root.appendingPathComponent("not/yet/there")

        let made = try FileSystemDispatchRecords(root: absent)
        let id = try write(into: made)

        #expect(try made.record(id) != nil)
    }

    // MARK: The same ending rule, on disk — ADR 018 clause 5

    @Test func `a second settle keeps the first ending`() throws {
        let id = try running()
        try store.settle(id, as: succeeded)

        #expect(throws: DispatchRecordRefusal.alreadyTerminal(id, state: .succeeded)) {
            try store.settle(id, as: failed)
        }
        #expect(try store.record(id)?.state == .succeeded)
    }

    @Test func `many settles racing produce exactly one ending`() throws {
        // Same caveat as the in-memory suite: this catches gross breakage, and
        // the rule is held by construction. Here the construction is a lock
        // around read-modify-rename — the filesystem does not provide
        // at-most-once by itself.
        for _ in 0..<50 {
            let id = try running()
            let committed = SettleCounter()

            DispatchQueue.concurrentPerform(iterations: 8) { _ in
                do {
                    try store.settle(id, as: succeeded)
                    committed.increment()
                } catch {}
            }

            #expect(committed.value == 1)
            #expect(try store.record(id)?.state == .succeeded)
        }
    }

    @Test func `settling an unknown identifier is refused, not invented`() {
        let absent = DispatchID()

        #expect(throws: DispatchRecordRefusal.noSuchRecord(absent)) {
            try store.settle(absent, as: succeeded)
        }
    }

    @Test func `settling with a verdict that is not an ending is refused`() throws {
        let id = try write()

        #expect(throws: DispatchRecordRefusal.notAnEnding(.running)) {
            try store.settle(id, as: Verdict(state: .running, strength: .exitCodeOnly))
        }
        #expect(try store.record(id)?.state == .queued)
    }

    // MARK: It is private — ADR 021 clause 2

    @Test func `the store's files are readable only by their owner`() throws {
        let id = try write()

        let directory = try FileManager.default
            .attributesOfItem(atPath: root.appendingPathComponent(id.value).path)
        let file = try FileManager.default.attributesOfItem(
            atPath: root.appendingPathComponent(id.value)
                .appendingPathComponent("record.json").path)

        #expect(directory[.posixPermissions] as? Int == 0o700)
        #expect(file[.posixPermissions] as? Int == 0o600,
                "a dispatch's task is the user's, and nobody else's to read")
    }

    // MARK: When the filesystem says no — ADR 021 clauses 5 and 11

    @Test func `a store that cannot write says so rather than pretending`() throws {
        let readOnly = root.appendingPathComponent("read-only")
        try FileManager.default.createDirectory(at: readOnly, withIntermediateDirectories: true)
        let store = try FileSystemDispatchRecords(root: readOnly)
        try FileManager.default.setAttributes([.posixPermissions: 0o500],
                                              ofItemAtPath: readOnly.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700],
                                                   ofItemAtPath: readOnly.path)
        }

        #expect(throws: DispatchRecordFault.self) {
            try store.write(DispatchRecord(id: DispatchID(), backend: "helper", task: "work",
                                           workspace: nil))
        }
    }

    @Test func `a record too damaged to read is a fault, not an empty dispatch`() throws {
        let id = try write()
        let file = root.appendingPathComponent(id.value).appendingPathComponent("record.json")
        try Data("{ this is not a record".utf8).write(to: file)

        #expect(throws: DispatchRecordFault.self) {
            try store.record(id)
        }
    }

    @Test func `a dispatch reserved but never recorded is a fault, not an absent one`() throws {
        // What a crash between reserving the directory and writing the record
        // leaves behind. It is evidence of an interrupted write, and calling it
        // "no such dispatch" would discard exactly the fact worth keeping.
        let id = DispatchID()
        try FileManager.default.createDirectory(at: root.appendingPathComponent(id.value),
                                                withIntermediateDirectories: true)

        #expect(throws: DispatchRecordFault.self) {
            try store.record(id)
        }
    }

    @Test func `a record whose state contradicts its verdict is a fault`() throws {
        // Damage that still parses. A stored `succeeded` with no verdict, or a
        // state disagreeing with the verdict's own state, cannot both be
        // believed — preferring one silently would turn damage into a
        // plausible lie.
        let id = try write()
        let file = root.appendingPathComponent(id.value).appendingPathComponent("record.json")
        try Data(#"{"backend":"helper","id":"\#(id.value)","state":"succeeded","task":"work"}"#
            .utf8).write(to: file)

        #expect(throws: DispatchRecordFault.self) {
            try store.record(id)
        }
    }

    @Test func `the store's root is private even when it was already there`() throws {
        let existing = root.appendingPathComponent("already-here")
        try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o755])

        _ = try FileSystemDispatchRecords(root: existing)

        let mode = try FileManager.default.attributesOfItem(atPath: existing.path)
        #expect(mode[.posixPermissions] as? Int == 0o700,
                "adopting a world-readable root would quietly publish every task in it")
    }

    @Test func `a settled record is still private`() throws {
        let id = try running()

        try store.settle(id, as: succeeded)

        let file = try FileManager.default.attributesOfItem(
            atPath: root.appendingPathComponent(id.value)
                .appendingPathComponent("record.json").path)
        #expect(file[.posixPermissions] as? Int == 0o600,
                "the rename must not hand back a more permissive file than the write did")
    }
}

/// Counts successful settles from several threads at once.
private final class SettleCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
