//: @use-case:dispatch.durability.a_record_outlives_the_process_that_wrote_it
import Foundation
import Testing

/// The journey for
/// `dispatch.durability.a_record_outlives_the_process_that_wrote_it`.
///
/// The row claims a dispatch cowork acknowledged is still there, whole, after
/// the process that acknowledged it has gone: the backend, the task and the
/// workspace grant exactly as recorded, an ending committed in one process being
/// the ending every other process reads, and no reader ever seeing half of
/// anything.
///
/// Nothing below the transport can answer it. A store instance sharing a process
/// with its writer is answering from the same memory that wrote it, and the
/// whole claim is about a reader that holds none of that memory. So this writes
/// with one real cowork, ends it, and reads with another.
@Suite
struct RecordOutlivesItsWriterJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    @Test func `what one process wrote down, another finds whole`() throws {
        let granted = URL(fileURLWithPath: stage.path("granted"))
        try FileManager.default.createDirectory(at: granted, withIntermediateDirectories: true)
        let environment = try stage.configured(
            stage.backend("talker", running: try stage.script("talker",
                                                              "printf 'the kettle boiled\\n'")))

        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "boil the kettle", "backend": "talker",
                          "workspace": granted.path]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let id = identifier(ran[2])

        let later = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                            environment: environment)
        let found = try #require(later[2]).text

        #expect(found.contains("id: \(id)"))
        #expect(found.contains("backend: talker"))
        #expect(found.contains("workspace: \(granted.path)"))
        #expect(found.contains("state: succeeded"))
        #expect(spokenOnStdout(found).contains("the kettle boiled"),
                "what the worker said survived the process that heard it")

        // The task is read off the store rather than the status, because the
        // status does not carry it. The row's claim is about what a later READER
        // finds, and the store is where a reader would look.
        let stored = try #require(storedRecord(id, under: records))
        #expect(stored["task"] as? String == "boil the kettle")
    }

    @Test func `an ending committed in one process is the ending another one reads`() throws {
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(
            stage.backend("loiterer", running: try stage.script("loiterer",
                                                                loiteringWorker(recording: pids))))

        let stopped = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "loiter", "backend": "loiterer", "workspace": NSNull()]) },
            { replies in
                _ = processesRecorded(in: pids)
                return .call(id: 3, "dispatch_cancel", ["id": identifier(replies[2])])
            },
        ], environment: environment)

        let id = identifier(stopped[2])
        defer { stopSurvivors(processesRecorded(in: pids)) }
        #expect(try #require(stopped[3]).text.contains("state: cancelled"))

        let later = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                            environment: environment)
        let read = try #require(later[2]).text

        #expect(read.contains("state: cancelled"))
        #expect(read.contains("verdict: cancelled (exit_code_only)"),
                "the strength of the judgement crossed the process boundary with it")
        #expect(read.contains("diagnostic: cancelled.requested"),
                "and so did what the ending was actually about")
    }

    @Test func `a reader watching a dispatch from start to finish never sees half a record`() throws {
        let environment = try stage.configured(
            stage.backend("talker", running: try stage.script("talker",
                                                              "printf 'halfway\\n'; sleep 1")))

        // A reader hammering the record for the whole life of a dispatch, which
        // is when it is written to most: queued, launching, running, the ending,
        // and the evidence after it. If installation were anything but atomic,
        // this is where the torn bytes would turn up.
        let watching = HammeringReader(records: records)
        watching.start()
        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "speak", "backend": "talker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        watching.stop()

        #expect(try #require(ran[3]).text.contains("state: succeeded"))
        #expect(watching.torn == 0, "a reader saw bytes that were neither one record nor the other")
        #expect(watching.truncated == 0, """
        a reader found the record file present and EMPTY \(watching.truncated) times. Installation \
        is stage-then-atomic-rename precisely so a reader taking no lock sees the whole old \
        record or the whole new one; a destination that is truncated and refilled in place puts \
        every unlocked reader in cowork — status, list, output, sweep — in front of a file with \
        nothing in it.
        """)
        #expect(watching.generations.count > 1,
                "the reader must have caught more than one version, or it raced nothing at all")
    }
}

/// A reader doing the one thing the store promises is safe: reading a record
/// with no lock, as fast as it can, while somebody else is writing it.
///
/// Its own type because the counting has to survive the thread it happens on.
/// A record file that is momentarily absent is not counted against the store —
/// a name being replaced is not a half-written record — but any bytes that fail
/// to decode into a record with an identifier are.
private final class HammeringReader: @unchecked Sendable {
    private let records: URL
    private let lock = NSLock()
    private var thread: Thread?
    private var running = true
    private var seenGenerations: Set<Int> = []
    private var tornReads = 0
    private var truncatedReads = 0

    init(records: URL) {
        self.records = records
    }

    var torn: Int { lock.withLock { tornReads } }
    /// A record file that EXISTS and is zero bytes. Counted apart from `torn`
    /// because it is a different defect with a different cause: torn means the
    /// bytes were a partial document, truncated means the destination had been
    /// emptied and not yet refilled.
    var truncated: Int { lock.withLock { truncatedReads } }
    var generations: Set<Int> { lock.withLock { seenGenerations } }

    func start() {
        let thread = Thread { [self] in
            while lock.withLock({ running }) {
                for directory in dispatchDirectories(under: records) {
                    let file = directory.appendingPathComponent("record.json")
                    // ABSENT and EMPTY are different observations, and folding
                    // them together is what blinded this reader to the window it
                    // exists to watch. A name that is momentarily absent is a
                    // rename in flight and proves nothing against the store. A
                    // file that is PRESENT and zero bytes is a destination that
                    // has been truncated and not yet refilled — the state an
                    // in-place write opens and an atomic rename cannot produce,
                    // because a rename publishes a whole file or nothing.
                    guard let data = try? Data(contentsOf: file) else { continue }
                    guard !data.isEmpty else {
                        lock.withLock { truncatedReads += 1 }
                        continue
                    }
                    guard let object = try? JSONSerialization.jsonObject(with: data)
                        as? [String: Any], object["id"] is String else {
                        lock.withLock { tornReads += 1 }
                        continue
                    }
                    if let generation = object["generation"] as? Int {
                        lock.withLock { _ = seenGenerations.insert(generation) }
                    }
                }
            }
        }
        self.thread = thread
        thread.start()
    }

    func stop() {
        lock.withLock { running = false }
        while thread?.isFinished == false { usleep(1000) }
    }
}
//: @use-case:end dispatch.durability.a_record_outlives_the_process_that_wrote_it
