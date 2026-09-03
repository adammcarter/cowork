@testable import CoworkKit
import Foundation
import Testing

/// What a detached dispatch's record has to carry, and why each of it.
///
/// A detached worker outlives the cowork that started it, so everything a LATER
/// cowork needs to account for it has to be on the disk — there is no live
/// object to ask. Three facts, and none of them can be derived from the others:
///
/// ```
///   attachment    whether anybody should go looking for this worker at all.
///                 Absent means `attached`, on every record ever written before
///                 this key existed, and an attached worker is settled by the
///                 owner-loss rules exactly as it always was.
///   worker        the pid AND the kernel start time. The pid alone is worthless
///                 by the time a later cowork reads it: the number may have been
///                 freed and reissued, and acting on it would be signalling or
///                 waiting on a stranger.
///   deadline      the absolute second the ceiling passes. `ContinuousClock`
///                 does not cross a process boundary, so a bound expressed as a
///                 duration from the spawn is unreadable to anyone but the
///                 process that spawned it.
/// ```
@Suite
struct ADetachedRecordCarriesTheWorkerAcrossProcessesTests {
    private let root: URL
    private let store: FileSystemDispatchRecords

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("detached-records-\(UUID().uuidString)")
        store = try FileSystemDispatchRecords(root: root)
    }

    /// A second store over the same root: this suite's stand-in for the next
    /// cowork, sharing nothing but the filesystem.
    private func reader() throws -> FileSystemDispatchRecords {
        try FileSystemDispatchRecords(root: root)
    }

    private let started = ProcessStartTime(seconds: 1_756_000_000, microseconds: 123_456)

    private func write(_ id: DispatchID = DispatchID(),
                       attachment: WorkerAttachment = .attached) throws -> DispatchID {
        try store.write(DispatchRecord(id: id, backend: "helper", task: "work",
                                       workspace: nil, attachment: attachment))
        return id
    }

    // MARK: Absence is history and never damage

    @Test func `a record that says nothing is a record whose worker was attached`() throws {
        let id = try write()
        #expect(try reader().record(id)?.attachment == .attached)
        #expect(try reader().record(id)?.worker == nil)
        #expect(try reader().record(id)?.deadline == nil)
    }

    @Test func `a record written before this key existed reads as attached`() throws {
        // The bytes of a real pre-detachment record, decoded by this build. It
        // is the whole point of the optional decode: a store that refused these
        // would make every dispatch on every existing machine unreadable.
        let id = DispatchID()
        let directory = root.appendingPathComponent(id.value)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try """
        {"backend":"helper","generation":1,"id":"\(id.value)","state":"queued",\
        "task":"work","version":4}
        """.write(to: directory.appendingPathComponent("record.json"),
                  atomically: true, encoding: .utf8)
        let read = try #require(try reader().record(id))
        #expect(read.attachment == .attached)
        #expect(read.worker == nil)
    }

    // MARK: What a later cowork reads back

    @Test func `a detached record says so to the next process`() throws {
        let id = try write(attachment: .detached)
        #expect(try reader().record(id)?.attachment == .detached)
    }

    @Test func `a detached record carries the NAME of its credential, so the next cowork can redact`() throws {
        let id = DispatchID()
        try store.write(DispatchRecord(id: id, backend: "helper", task: "work",
                                       workspace: nil, attachment: .detached,
                                       credentialReference: "env:HELPER_KEY"))
        #expect(try reader().record(id)?.credentialReference == "env:HELPER_KEY")
        // The record is read by every later cowork on this root, so the bytes
        // on disk name the credential and never hold it.
        let bytes = try String(contentsOf: store.recordFile(of: id), encoding: .utf8)
        #expect(bytes.contains("env:HELPER_KEY"))
    }

    @Test func `a record that names no credential reads as naming none`() throws {
        let id = try write(attachment: .detached)
        #expect(try reader().record(id)?.credentialReference == nil)
    }

    @Test func `the worker's pid and its start time cross together`() throws {
        let id = try write(attachment: .detached)
        try store.noteWorker(id, RecordedWorker(pid: 4242, started: started, group: 4242))

        let read = try #require(try reader().record(id)?.worker)
        #expect(read.pid == 4242)
        #expect(read.group == 4242)
        // BOTH halves of the start time, exactly. The comparison a later cowork
        // makes is equality of the raw kernel pair, so a microsecond dropped in
        // the crossing would make every adoption look like a reused pid.
        #expect(read.started == started)
    }

    @Test func `a worker recorded without its start time is not a worker`() throws {
        // Half a pair is not an identity. A record carrying a pid and no start
        // time would invite exactly the reuse kill the pair exists to prevent,
        // so the decoder refuses to assemble one.
        let id = try write(attachment: .detached)
        let directory = root.appendingPathComponent(id.value)
        let file = directory.appendingPathComponent("record.json")
        var stored = try String(contentsOf: file, encoding: .utf8)
        stored = stored.replacingOccurrences(
            of: "\"attachment\":\"detached\"",
            with: "\"attachment\":\"detached\",\"workerPID\":4242")
        try stored.write(to: file, atomically: true, encoding: .utf8)
        #expect(try reader().record(id)?.worker == nil)
    }

    @Test func `the ceiling crosses as an absolute second`() throws {
        let id = try write(attachment: .detached)
        try store.noteWorker(id, RecordedWorker(pid: 51, started: started, group: 51),
                             deadline: 1_756_000_060)
        #expect(try reader().record(id)?.deadline == 1_756_000_060)
    }

    @Test func `a run with no ceiling records no deadline`() throws {
        let id = try write(attachment: .detached)
        try store.noteWorker(id, RecordedWorker(pid: 51, started: started, group: 51))
        // Absent and never a distant number. A deadline conjured here would
        // have a later cowork stop a worker at a bound nobody wrote down.
        #expect(try reader().record(id)?.deadline == nil)
    }

    // MARK: The two facts a later cowork acts on

    @Test func `a worker whose start time differs is not this record's worker`() throws {
        let recorded = RecordedWorker(pid: 900, started: started, group: 900)
        let elsewhere = ProcessIdentity(
            started: ProcessStartTime(seconds: started.seconds + 1,
                                      microseconds: started.microseconds),
            group: 900, parent: 1)
        #expect(!recorded.isStill(elsewhere))
    }

    @Test func `a worker whose start time matches is this record's worker`() throws {
        let recorded = RecordedWorker(pid: 900, started: started, group: 900)
        #expect(recorded.isStill(ProcessIdentity(started: started, group: 900, parent: 1)))
    }

    @Test func `a bound that has already passed is past at the second it names`() {
        let worker = RecordedWorker(pid: 1, started: started, group: 1)
        #expect(worker.isPast(deadline: 100, at: 101))
        #expect(!worker.isPast(deadline: 100, at: 100))
        // No bound is never past. A run the row gave no ceiling is one nothing
        // may stop for time, however long it has been going.
        #expect(!worker.isPast(deadline: nil, at: .max))
    }
}
