import Foundation

// What the TTL journeys need in one place: the age as a user writes it, a
// worker whose bytes are worth arguing about, and a way to put a seal time on
// a generation that a test can choose.
//
// Shared rather than copied for the reason `PurgedGenerations` gives — every
// helper here spells out a key or a path, and two spellings would be two
// journeys able to disagree about what they measured.
//
// **Nothing here waits for a transcript to get old.** A journey that slept out
// a ninety-day age would never run, and one that shortened the age to make
// itself runnable would be testing a rule nobody ships. So the seal time is
// PLANTED into the manifest instead — which is also the only way to write the
// three manifests the sweep must refuse to judge, because cowork will never
// seal one of them.

// MARK: The age, as a user writes it

/// The `[retention]` table with the age as the thing under test.
///
/// The three byte budgets are named explicitly rather than defaulted so that a
/// journey about AGE cannot fail for a reason about SIZE: the sealed ceiling is
/// far larger than anything these workers produce, so the quota has nothing to
/// do and every deletion a journey sees is the age rule's.
///
/// The value is a string, so a journey can write something the format cannot
/// read and watch it be refused.
func retentionAged(_ ttlSeconds: String, sealed: Int = 8_388_608,
                   perSource: Int = 262_144, live: Int = 8_388_608) -> String {
    """
    [retention]
    live_bytes_per_source = \(perSource)
    live_bytes_total = \(live)
    sealed_bytes_total = \(sealed)
    ttl_seconds = \(ttlSeconds)

    """
}

// MARK: A worker with enough to say to matter

/// A worker that emits exactly `lines` × 64 bytes on stdout and then exits.
///
/// The payload is conspicuous on purpose: every line carries `TTL JOURNEY:`, so
/// bytes found anywhere they should not be can be traced to the suite that
/// wrote them rather than mistaken for a user's own transcript. It is inert —
/// `printf` and arithmetic, and nothing that touches anything outside the pipe.
func agedWorker(lines: Int) -> String {
    """
    i=0
    while [ $i -lt \(lines) ]; do
      printf 'TTL JOURNEY: sealed bytes an age rule has to account for %06d\\n' "$i"
      i=$((i+1))
    done
    """
}

// MARK: Running enough work to argue about

/// `count` dispatches, one after another in one session, each waited out before
/// the next starts.
///
/// Sequential on purpose: an age rule is about the order things were sealed in
/// rather than about which one happened to finish first. One session
/// throughout, ended by closing the pipe, so every seal is committed by the
/// process that owned the worker before anything is read back.
///
/// `beforeTheLast` is handed the identifier of the second-to-last run, once that
/// run has been waited out and before the last one is dispatched. It is the only
/// way to plant something onto a transcript and still have the NEXT SEAL in this
/// same session be what judges it.
///
/// **A journey that planted between two sessions would be judging nothing, and
/// that is measured rather than feared.** Cowork sweeps on age at STARTUP as
/// well as at seal, and the startup sweep is not the one most of these journeys
/// mean to observe. A root holding three 77,249-byte generations was planted
/// with one day-old seal time and then handed to a second session: the handshake
/// alone took the root to 154,498 bytes, so the seal that followed measured
/// three generations where the fixture had arranged four, and a ceiling only
/// four could breach was never approached. Every assertion downstream still
/// passed, on a root the rule under test had never had to decide anything about.
func ranAged(_ count: Int, to backend: String, in environment: [String: String],
             labelled label: String = "fill the root",
             beforeTheLast planting: ((String) throws -> Void)? = nil) throws -> [String] {
    var steps: [([Int: [String: Any]]) -> Message] = [
        { _ in .initialize }, { _ in .initialized },
    ]
    // A step cannot throw, so a plant that failed is carried out of the session
    // and raised after it. Swallowed here it would be a journey asserting on an
    // arrangement it never made.
    var plantingFault: Error?
    for index in 0..<count {
        let call = 10 + index * 2
        steps.append { replies in
            if index == count - 1, index > 0, let planting {
                do { try planting(identifier(replies[10 + (index - 1) * 2])) }
                catch { plantingFault = plantingFault ?? error }
            }
            return .call(id: call, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "TTL JOURNEY: \(label), run \(index)",
                          "backend": backend, "workspace": NSNull()])
        }
        steps.append { replies in
            .call(id: call + 1, "dispatch_wait",
                  ["id": identifier(replies[call]), "timeout_seconds": 60])
        }
    }
    let ran = try drain(steps, environment: environment)
    if let plantingFault { throw plantingFault }
    let identifiers = (0..<count).map { identifier(ran.replies[10 + $0 * 2]) }
    // A fixture that produced no dispatch has nothing to say about an age rule,
    // and it must not report that as one. The ordinary cause is the whole
    // reason these suites exist: the configuration names `ttl_seconds`, this
    // build's closed schema has never heard of the key, and cowork refuses the
    // file rather than serving a single tool on top of it.
    guard identifiers.allSatisfy({ !$0.isEmpty }) else {
        throw FixtureFault.nothingDispatched(count: count, backend: backend)
    }
    return identifiers
}

/// A journey's own setup did not happen, said as its own kind of failure.
enum FixtureFault: Error, CustomStringConvertible {
    case nothingDispatched(count: Int, backend: String)

    var description: String {
        switch self {
        case let .nothingDispatched(count, backend):
            """
            cowork returned no identifier for \(count) dispatch(es) to `\(backend)`, so this \
            journey never got a sealed transcript to age. The usual cause is that the \
            configuration names `retention.ttl_seconds` and cowork refused the whole file — \
            which is itself the first thing this slice has to change.
            """
        }
    }
}

/// One whole cowork process that starts, answers a handshake, and leaves
/// without sealing anything.
///
/// It exists for one claim and cannot prove it any other way: the sweep runs at
/// STARTUP as well as at seal. A journey that used `output` or `list` to
/// trigger it would prove the same thing, but this one carries no other reason
/// for a generation to go — no seal, no page, no reclaim of any kind.
@discardableResult
func startedAndLeft(_ environment: [String: String]) throws -> Outcome {
    try drain([{ _ in .initialize }, { _ in .initialized }], environment: environment)
}

// MARK: Putting a seal time on a generation

/// The generation file a dispatch published, or `nil` when it has none.
func publishedGeneration(of id: String, under records: URL) -> URL? {
    sealedGenerations(under: records)
        .first { $0.dispatch == id && !$0.file.lastPathComponent.hasPrefix(".") }?.file
}

/// What one generation's manifest says about itself, as the JSON on the disk.
///
/// Read as JSON rather than through `OutputGeneration.Manifest`, because the
/// whole question here is what the FILE carries — including a version this
/// build has never heard of and a field it may not have grown yet. A decoder
/// that only knows this build's shape cannot answer either.
func manifestOnDisk(of id: String, under records: URL) throws -> [String: Any] {
    guard let file = publishedGeneration(of: id, under: records) else {
        throw PlantingFault.couldNotWrite("no generation for \(id)")
    }
    return try manifestOnDisk(at: file).manifest
}

/// The manifest of an open generation file, and the bytes on either side of it.
private func manifestOnDisk(at file: URL)
    throws -> (manifest: [String: Any], payload: Data) {
    // The generation's own first line. Spelled out here rather than borrowed,
    // because a journey asserting on a durable file format must not be able to
    // agree with a build that changed it.
    let magic = Data("cowork-output-1\n".utf8)
    let bytes = try Data(contentsOf: file)
    guard bytes.count > magic.count, bytes.prefix(magic.count) == magic else {
        throw PlantingFault.couldNotWrite("\(file.lastPathComponent) is not a generation")
    }
    let rest = bytes.dropFirst(magic.count)
    guard let newline = rest.firstIndex(of: UInt8(ascii: "\n")),
          let length = Int(String(decoding: rest[rest.startIndex..<newline], as: UTF8.self)),
          bytes.count >= newline + 1 + length else {
        throw PlantingFault.couldNotWrite("\(file.lastPathComponent) has no readable header")
    }
    let start = newline + 1
    guard let object = try JSONSerialization.jsonObject(
        with: Data(bytes[start..<(start + length)])) as? [String: Any] else {
        throw PlantingFault.couldNotWrite("\(file.lastPathComponent) has no manifest object")
    }
    return (object, Data(bytes[(start + length)...]))
}

/// Rewrite one generation's manifest in place, leaving its payload untouched.
///
/// The extents are offsets INTO the payload rather than into the file, so a
/// header that changes length moves nothing a reader depends on. The checksums
/// cover the payload alone and are equally undisturbed — which is what makes a
/// planted manifest a fair fixture rather than a corrupted file.
func rewriteManifest(of id: String, under records: URL,
                     _ mutate: (inout [String: Any]) -> Void) throws {
    guard let file = publishedGeneration(of: id, under: records) else {
        throw PlantingFault.couldNotWrite("no generation for \(id)")
    }
    let read = try manifestOnDisk(at: file)
    var manifest = read.manifest
    mutate(&manifest)
    let header = try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys])

    var rewritten = Data("cowork-output-1\n".utf8)
    rewritten.append(Data("\(header.count)\n".utf8))
    rewritten.append(header)
    rewritten.append(read.payload)
    // In place rather than atomically, so the file keeps the inode and the
    // permissions cowork gave it and nothing about the fixture is a fact the
    // seal did not establish.
    try rewritten.write(to: file, options: [])
}

/// The key a manifest records its seal time under.
///
/// One spelling, in one place. Two would be a suite able to plant a time under
/// a name the sweep does not read and then conclude the sweep skipped it.
let sealTimeKey = "sealed_at_unix_seconds"

/// The manifest version that carries a seal time.
let versionWithASealTime = 3

/// Put a seal time on a generation, as a manifest carrying one would.
///
/// Both fields together, always: a time without the version says nothing about
/// whether it can be trusted, and the version without a time is the manifest
/// this cannot make.
func plantSealTime(of id: String, under records: URL, at when: Date,
                   version: Int = versionWithASealTime) throws {
    try rewriteManifest(of: id, under: records) { manifest in
        manifest["version"] = version
        manifest[sealTimeKey] = Int(when.timeIntervalSince1970)
    }
}

/// Take a generation back to a manifest from before seal times existed.
func plantNoSealTime(of id: String, under records: URL, version: Int = 2) throws {
    try rewriteManifest(of: id, under: records) { manifest in
        manifest["version"] = version
        manifest.removeValue(forKey: sealTimeKey)
    }
}

// MARK: Ages a journey writes out rather than computes

/// Ninety days, in seconds: the age a machine that named none runs under.
let standingAgeSeconds = 90 * 24 * 60 * 60

/// An age long enough that nothing a journey seals reaches it by accident, and
/// short enough that a planted time can be comfortably past it.
let anHourOfAge = 3600
