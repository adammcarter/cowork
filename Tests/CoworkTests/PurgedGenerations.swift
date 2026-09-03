import Foundation

// What the `purge` journeys need in one place: the ceiling as a caller writes
// it, a worker that produces enough sealed bytes to argue about, and a way to
// count what is actually on the disk.
//
// Shared rather than copied for the reason `ListedRows` and `OutputPages` give
// — every helper here spells out a key or a path, and two spellings would be
// two journeys able to disagree about what they measured.

// MARK: The ceiling, as a user writes it

/// The `[retention]` table, with the sealed ceiling as the thing under test.
///
/// The two live budgets are named explicitly rather than defaulted so that a
/// journey about the DISK cannot fail for a reason about MEMORY: the per-source
/// ring is larger than anything these workers emit, so nothing is evicted
/// before it is sealed and the sealed size is the whole of what was said.
func sealedCeiling(_ bytes: Int, perSource: Int = 262_144, live: Int = 8_388_608) -> String {
    """
    [retention]
    live_bytes_per_source = \(perSource)
    live_bytes_total = \(live)
    sealed_bytes_total = \(bytes)

    """
}

// MARK: A worker with enough to say to matter

/// A worker that emits roughly `lines` × 72 bytes on stdout and then exits.
///
/// The payload is conspicuous on purpose: every line carries `PURGE JOURNEY:`,
/// so bytes found anywhere they should not be can be traced to the suite that
/// wrote them rather than mistaken for a user's own transcript.
func noisyWorker(lines: Int) -> String {
    """
    i=0
    while [ $i -lt \(lines) ]; do
      printf 'PURGE JOURNEY: sealed bytes a ceiling has to account for %06d\\n' "$i"
      i=$((i+1))
    done
    """
}

// MARK: Running enough work to argue about

/// `count` dispatches, one after another in one session, each waited out before
/// the next starts.
///
/// Sequential on purpose: "the oldest" has to be a fact about the order they
/// ran in rather than about which one happened to finish first. One session
/// throughout, ended by closing the pipe, so every seal is committed by the
/// process that owned the worker before anything is read back.
func ranInOrder(_ count: Int, to backend: String, in environment: [String: String],
                labelled label: String = "fill the ceiling") throws -> [String] {
    var steps: [([Int: [String: Any]]) -> Message] = [
        { _ in .initialize }, { _ in .initialized },
    ]
    for index in 0..<count {
        let call = 10 + index * 2
        steps.append { _ in
            .call(id: call, "dispatch_start",
                  ["intent": "a journey dispatch", "task": "PURGE JOURNEY: \(label), run \(index)",
                   "backend": backend, "workspace": NSNull()])
        }
        steps.append { replies in
            .call(id: call + 1, "dispatch_wait",
                  ["id": identifier(replies[call]), "timeout_seconds": 60])
        }
    }
    let ran = try drain(steps, environment: environment)
    return (0..<count).map { identifier(ran.replies[10 + $0 * 2]) }
}

// MARK: Counting what is really on the disk

/// Every sealed generation file under a records root, by the dispatch that owns
/// it.
///
/// The design's own place: `<records>/<id>/output/`, beside the record and
/// never inside a caller-supplied workspace. Dot-files are included rather than
/// skipped, because a `.g_….partial` left behind by an interrupted seal is
/// occupying the ceiling exactly as much as a published one.
func sealedGenerations(under records: URL) -> [(dispatch: String, file: URL, bytes: Int)] {
    let manager = FileManager.default
    guard let dispatches = try? manager.contentsOfDirectory(atPath: records.path) else { return [] }
    var found: [(String, URL, Int)] = []
    for dispatch in dispatches.sorted() {
        let home = records.appendingPathComponent(dispatch).appendingPathComponent("output")
        guard let names = try? manager.contentsOfDirectory(atPath: home.path) else { continue }
        for name in names.sorted() {
            let file = home.appendingPathComponent(name)
            var status = stat()
            guard lstat(file.path, &status) == 0, (status.st_mode & S_IFMT) == S_IFREG else {
                continue
            }
            found.append((dispatch, file, Int(status.st_size)))
        }
    }
    return found
}

/// What the sealed generations occupy on this root, in bytes.
func sealedBytesOnDisk(under records: URL) -> Int {
    sealedGenerations(under: records).reduce(0) { $0 + $1.bytes }
}

/// What ONE dispatch's generations occupy, in bytes.
///
/// A journey arranging a ceiling has to be able to say what one transcript
/// weighs, not only what the root does: a total measured before a seal plus the
/// generation that seal published is the usage the sealer itself faced, and no
/// later reading of the root can recover it once a rule has deleted something.
func sealedBytes(of id: String, under records: URL) -> Int {
    sealedGenerations(under: records)
        .filter { $0.dispatch == id }
        .reduce(0) { $0 + $1.bytes }
}

/// The same, written out so a failed assertion says which dispatch is holding
/// what rather than only that the total is wrong.
func sealedBytesBreakdown(under records: URL) -> String {
    let rows = sealedGenerations(under: records).map {
        "  \($0.dispatch)  \($0.file.lastPathComponent)  \($0.bytes) bytes"
    }
    guard !rows.isEmpty else { return "  (no sealed generation is on the disk)" }
    return rows.joined(separator: "\n")
}

/// Whether this dispatch still has a published generation on the disk.
func hasGenerationOnDisk(_ id: String, under records: URL) -> Bool {
    sealedGenerations(under: records).contains { $0.dispatch == id && !$0.file.lastPathComponent
        .hasPrefix(".") }
}

/// Stamp a dispatch's generation, and the directory holding it, with a time.
///
/// The record carries no time of its own, so the filesystem's is the only
/// ordering signal there is — which is exactly why a journey has to be able to
/// write a nonsense one. Skew, a hand edit and a restored backup all arrive
/// looking like this.
func stampGeneration(of id: String, under records: URL, at when: Date) throws {
    let home = records.appendingPathComponent(id).appendingPathComponent("output")
    for entry in sealedGenerations(under: records) where entry.dispatch == id {
        try FileManager.default.setAttributes([.modificationDate: when,
                                               .creationDate: when],
                                              ofItemAtPath: entry.file.path)
    }
    try FileManager.default.setAttributes([.modificationDate: when, .creationDate: when],
                                          ofItemAtPath: home.path)
}
