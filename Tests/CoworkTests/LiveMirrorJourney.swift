import Darwin
import Foundation
import Testing

/// The per-dispatch mirror as a caller can actually observe it: files growing
/// while the worker and its owning cowork process are both still alive.
@Suite(.serialized)
struct LiveMirrorJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private enum Finish {
        case cancel
        case settle
    }

    private struct FileSample: Sendable {
        let inode: UInt64
        let size: Int
    }

    struct ManifestCase: Sendable, CustomTestStringConvertible {
        let name: String
        let bytes: Int

        var testDescription: String { name }
    }

    private static let manifestCases = [
        ManifestCase(name: "under the ring bound", bytes: 512),
        ManifestCase(name: "over the ring bound", bytes: (1 << 20) + 4_096),
    ]

    private func run(
        _ name: String,
        worker: String,
        finish: Finish,
        inspect: @escaping (String, URL, String, [String: String]) -> Void
    ) throws -> [Int: [String: Any]] {
        let script = try stage.script(name, worker)
        let environment = try stage.configured(stage.backend(name, running: script))
        let records = URL(fileURLWithPath: try #require(environment["COWORK_RECORDS"]))

        var steps: [([Int: [String: Any]]) -> Message] = [
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "exercise the live mirror", "backend": name,
                          "workspace": NSNull()]) },
            { replies in
                let id = minted(replies, at: 2)
                inspect(id, records, replies[2]?.text ?? "", environment)
                switch finish {
                case .cancel:
                    return .call(id: 3, "dispatch_cancel", ["id": id])
                case .settle:
                    return .call(id: 3, "dispatch_wait", ["id": id, "timeout_seconds": 30])
                }
            },
        ]
        if case .cancel = finish {
            steps.append { replies in
                .call(id: 4, "dispatch_wait", ["id": minted(replies, at: 2), "timeout_seconds": 30])
            }
        }
        return try converse(steps, environment: environment)
    }

    private func live(_ source: String, id: String, records: URL) -> URL {
        records.appendingPathComponent(id).appendingPathComponent("live")
            .appendingPathComponent(source)
    }

    private func waitForData(
        at file: URL,
        atLeast bytes: Int = 1,
        for seconds: TimeInterval = 2
    ) -> Data? {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let data = try? Data(contentsOf: file), data.count >= bytes { return data }
            usleep(5_000)
        }
        return nil
    }

    private func waitForAccount(
        at file: URL,
        bytesRead: Int? = nil,
        mirrorGenerationAtLeast: Int? = nil,
        for seconds: TimeInterval = 2
    ) -> String? {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let text = try? String(contentsOf: file, encoding: .utf8), !text.isEmpty {
                let fields = accountFields(text)
                if let bytesRead, fields["bytes-read"]?.last != String(bytesRead) {
                    usleep(5_000)
                    continue
                }
                if let minimum = mirrorGenerationAtLeast {
                    let generation = Int(fields["mirror-generation"]?.last ?? "") ?? 0
                    if generation < minimum {
                        usleep(5_000)
                        continue
                    }
                }
                return text
            }
            usleep(5_000)
        }
        return nil
    }

    private func accountFields(_ text: String) -> [String: [String]] {
        var fields: [String: [String]] = [:]
        for line in text.split(separator: "\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon])
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            fields[key, default: []].append(value)
        }
        return fields
    }

    private func fileSample(_ file: URL) -> FileSample? {
        var status = stat()
        guard lstat(file.path, &status) == 0, (status.st_mode & S_IFMT) == S_IFREG else {
            return nil
        }
        return FileSample(inode: UInt64(status.st_ino), size: Int(status.st_size))
    }

    private func monitorToken(in rendering: String) -> String? {
        let expression = try? NSRegularExpression(
            pattern: #"(?m)^monitor: '[^']+' monitor ([A-Za-z0-9]+) "#)
        let range = NSRange(rendering.startIndex..., in: rendering)
        guard let match = expression?.firstMatch(in: rendering, range: range),
              let tokenRange = Range(match.range(at: 1), in: rendering) else { return nil }
        return String(rendering[tokenRange])
    }

    private func sealedStandardOutput(id: String, records: URL)
        -> (manifest: [String: Any], bytes: Data)?
    {
        let output = records.appendingPathComponent(id).appendingPathComponent("output")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: output.path),
              let name = names.first(where: { !$0.hasPrefix(".") }),
              let file = try? Data(contentsOf: output.appendingPathComponent(name)) else {
            return nil
        }

        let magic = Data("cowork-output-1\n".utf8)
        guard file.starts(with: magic),
              let lengthEnd = file[magic.count...].firstIndex(of: 0x0A),
              let length = Int(String(decoding: file[magic.count..<lengthEnd], as: UTF8.self))
        else { return nil }
        let headerStart = file.index(after: lengthEnd)
        let headerEnd = headerStart + length
        guard headerEnd <= file.endIndex,
              let manifest = try? JSONSerialization.jsonObject(
                with: file[headerStart..<headerEnd]) as? [String: Any],
              let source = manifest["stdout"] as? [String: Any],
              let offset = source["offset"] as? Int,
              let count = source["length"] as? Int else { return nil }
        let payloadStart = headerEnd
        guard payloadStart + offset + count <= file.endIndex else { return nil }
        return (manifest, Data(file[(payloadStart + offset)..<(payloadStart + offset + count)]))
    }

    @Test func `an under-bound worker is mirrored byte for byte with no gap`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("exact-pids")
        defer {
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }
        let expected = Data("MIRROR-0123456789".utf8)
        var mirrored: Data?
        var account: String?

        _ = try run("exact", worker: """
        printf '%s\n' "$$" > '\(pids)'
        printf 'MIRROR-0123456789'
        sleep 2
        """, finish: .cancel) { id, records, _, _ in
            mirrored = waitForData(at: live("stdout", id: id, records: records),
                                   atLeast: expected.count)
            account = waitForAccount(
                at: live("stdout.account", id: id, records: records))
        }

        #expect(mirrored == expected)
        #expect(account.map(accountFields)?["mirror-gap-bytes"]?.last == "0")
    }

    @Test func `flushes append without replacing or shrinking the byte file`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("append-pids")
        defer {
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }
        var samples: [FileSample] = []

        _ = try run("append", worker: """
        printf '%s\n' "$$" > '\(pids)'
        i=0
        while [ "$i" -lt 20 ]; do
          printf '0123456789abcdef0123456789abcdef'
          i=$((i + 1))
          sleep 0.05
        done
        sleep 2
        """, finish: .cancel) { id, records, _, _ in
            let file = live("stdout", id: id, records: records)
            _ = waitForData(at: file)
            for _ in 0..<20 {
                if let sample = fileSample(file) { samples.append(sample) }
                usleep(50_000)
            }
        }

        #expect(samples.count >= 2)
        #expect(Set(samples.map(\.inode)).count == 1, "append flushes keep one inode")
        #expect(Set(samples.map(\.size)).count >= 2, "more than one flush was observed")
        #expect(zip(samples, samples.dropFirst()).allSatisfy { $0.size <= $1.size },
                "a live byte file is never truncated in place")
    }

    @Test func `rotation keeps one old generation and one fresh byte file`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("rotation-pids")
        defer {
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }
        var old: FileSample?
        var fresh: FileSample?
        var account: String?

        _ = try run("rotation", worker: """
        printf '%s\n' "$$" > '\(pids)'
        i=0
        while [ "$i" -lt 192 ]; do
          dd if=/dev/zero bs=8192 count=1 2>/dev/null
          i=$((i + 1))
          sleep 0.01
        done
        sleep 2
        """, finish: .cancel) { id, records, _, _ in
            let rotated = live("stdout.0", id: id, records: records)
            _ = waitForData(at: rotated)
            old = fileSample(rotated)
            fresh = fileSample(live("stdout", id: id, records: records))
            // stdout.0 is created at LiveMirror.swift:73; the account that
            // describes it is published only after append returns (flush →
            // publish at lines 56/78). Seeing the rotated file on disk does
            // not entitle a reader to mirror-generation >= 1 yet, so wait for
            // that account condition rather than sampling the first account
            // that happens to exist.
            account = waitForAccount(
                at: live("stdout.account", id: id, records: records),
                mirrorGenerationAtLeast: 1)
        }

        let total = (old?.size ?? 0) + (fresh?.size ?? 0)
        #expect(old != nil && fresh != nil)
        #expect(total >= 1 << 20 && total <= 2 << 20)
        #expect(Int(account.map(accountFields)?["mirror-generation"]?.last ?? "") ?? 0 >= 1)
    }

    @Test func `standard output and standard error stay in separate mirror files`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("channels-pids")
        defer {
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }
        var stdout: Data?
        var stderr: Data?

        _ = try run("channels", worker: """
        printf '%s\n' "$$" > '\(pids)'
        printf 'ONLY-STDOUT'
        printf 'ONLY-STDERR' >&2
        sleep 2
        """, finish: .cancel) { id, records, _, _ in
            stdout = waitForData(at: live("stdout", id: id, records: records), atLeast: 11)
            stderr = waitForData(at: live("stderr", id: id, records: records), atLeast: 11)
        }

        #expect(stdout == Data("ONLY-STDOUT".utf8))
        #expect(stderr == Data("ONLY-STDERR".utf8))
        #expect(stdout?.range(of: Data("ONLY-STDERR".utf8)) == nil)
        #expect(stderr?.range(of: Data("ONLY-STDOUT".utf8)) == nil)
    }

//: @use-case:monitor.an_arrival_count_moves_only_on_the_channel_that_received_bytes

    /// Which channel the fixture speaks on. The claim is one claim — an account
    /// reports arrivals on ITS channel and on no other — and only the speaker
    /// differs, so it is parameterised rather than written twice. Two arms also
    /// make it a rule instead of a constant: an arm that only ever watched the
    /// silent channel would pass on a build that published zero everywhere.
    struct SpeakingChannel: Sendable, CustomTestStringConvertible {
        let spoke: String
        let silent: String
        var testDescription: String { "\(spoke) speaks, \(silent) does not" }
    }

    private static let speakingChannels = [
        SpeakingChannel(spoke: "stdout", silent: "stderr"),
        SpeakingChannel(spoke: "stderr", silent: "stdout"),
    ]

    /// An account whose heartbeat has moved past a beat already seen — so what
    /// it says was published AFTER the event this journey staged, and not before
    /// it. Without this the silent channel could be read at a beat that predates
    /// the write, and a build that reports arrivals it never had would pass.
    private func accountRepublished(at file: URL, after beat: UInt64,
                                    within seconds: TimeInterval = 8) -> String? {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let text = try? String(contentsOf: file, encoding: .utf8), !text.isEmpty,
               let seen = UInt64(accountFields(text)["mirror-heartbeat"]?.last ?? ""),
               seen > beat {
                return text
            }
            usleep(20_000)
        }
        return nil
    }

    /// WHAT A FIELD NAMED FOR ARRIVAL MUST COUNT.
    ///
    /// `last-arrival-flush` is published from `LiveMirror.swift:127` out of the
    /// same variable as `flush-sequence` on the line beside it, and that variable
    /// — `sequence`, declared at `LiveMirror.swift:35` — belongs to the MIRROR
    /// rather than to a channel. `flush()` bumps it once for whichever channel
    /// moved (`:100`) and `beat()` then republishes BOTH accounts (`:84`), so a
    /// channel that has never received a byte publishes a non-zero arrival count
    /// the moment the other channel receives one.
    ///
    /// Two facts are lost together and neither is recoverable from the other:
    /// the field named for arrival carries no arrival information at all, and
    /// `flush-sequence` — documented at `LiveMirror.swift:40` as moving "when and
    /// only when a channel's read moved" — moves on a channel whose read did not.
    /// A reader deciding whether a worker has gone quiet on stderr is reading a
    /// number that stdout wrote.
    ///
    /// Asserted on the ACCOUNT FILE, which is the surface: `MirrorLiveness` and
    /// `Monitor` both read these files and nothing else, so a number that is
    /// wrong here is wrong everywhere downstream of it.
    @Test(arguments: speakingChannels)
    func `an arrival count moves only on the channel that received bytes`(
        _ subject: SpeakingChannel) throws
    {
        #expect(canaryIsAbsent)
        let pids = stage.path("arrival-\(subject.spoke)-pids")
        defer {
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }
        let said = "ARRIVAL-ON-\(subject.spoke.uppercased())"
        let redirect = subject.spoke == "stderr" ? " >&2" : ""
        var spoke: String?
        var silent: String?

        _ = try run("arrival-\(subject.spoke)", worker: """
        printf '%s\n' "$$" > '\(pids)'
        printf '%s'\(redirect) '\(said)'
        sleep 6
        """, finish: .cancel) { id, records, _, _ in
            let spokenFile = live("\(subject.spoke).account", id: id, records: records)
            let silentFile = live("\(subject.silent).account", id: id, records: records)
            spoke = waitForAccount(at: spokenFile, bytesRead: said.utf8.count, for: 6)
            let beat = UInt64(accountFields(spoke ?? "")["mirror-heartbeat"]?.last ?? "") ?? 0
            silent = accountRepublished(at: silentFile, after: beat)
        }

        let speaking = accountFields(try #require(spoke, """
            the fixture never got its bytes into \(subject.spoke)'s account, so there is no \
            arrival for either channel to be right or wrong about
            """))
        let quiet = accountFields(try #require(silent, """
            \(subject.silent) has no account republished after the write. Both channels are \
            published on the beat, so its absence is a fixture failure rather than a verdict
            """))

        #expect(quiet["bytes-read"]?.last == "0", """
            the staging holds only if \(subject.silent) really received nothing: it reports \
            \(quiet["bytes-read"]?.last ?? "nothing")
            """)
        #expect((UInt64(speaking["last-arrival-flush"]?.last ?? "") ?? 0) > 0, """
            \(subject.spoke) received \(said.utf8.count) bytes and its account still reports \
            `last-arrival-flush: \(speaking["last-arrival-flush"]?.last ?? "nothing")`. A \
            counter that never moves on arrival is as useless as one that moves without it
            """)

        // THE MEASUREMENT. One channel spoke; the other did not. Its account
        // must carry no evidence of an arrival, because none arrived there.
        #expect(quiet["last-arrival-flush"]?.last == "0", """
            \(subject.silent) received no bytes at all and its account reports \
            `last-arrival-flush: \(quiet["last-arrival-flush"]?.last ?? "nothing")`. The field \
            is published from `sequence` (`LiveMirror.swift:127`), which is the MIRROR'S \
            counter and not the channel's — so \(subject.spoke)'s arrival is being reported as \
            \(subject.silent)'s, and a reader asking whether \(subject.silent) has gone quiet \
            is reading a number \(subject.spoke) wrote. Arrival needs a counter on `Channel`
            """)
        #expect(quiet["flush-sequence"]?.last == "0", """
            and the same shared counter puts `flush-sequence: \
            \(quiet["flush-sequence"]?.last ?? "nothing")` on a channel whose read never \
            moved — which is not what `flush-sequence` means. `LiveMirror.swift:40` says it \
            "moves when and only when a channel's read moved", and `monitor.yml` says the \
            same. Moving `sequence` off the mirror and onto `Channel` settles this line and \
            the one above it together
            """)
    }

//: @use-case:end monitor.an_arrival_count_moves_only_on_the_channel_that_received_bytes

    @Test func `an account is never absent or partial after its first publication`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("atomic-account-pids")
        defer {
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }
        var sawAccount = false
        var sampled = 0
        var malformed = 0

        _ = try run("atomic-account", worker: """
        printf '%s\n' "$$" > '\(pids)'
        i=0
        while [ "$i" -lt 200 ]; do
          printf 'account-line-%04d\n' "$i"
          i=$((i + 1))
          sleep 0.01
        done
        sleep 2
        """, finish: .cancel) { id, records, _, _ in
            let file = live("stdout.account", id: id, records: records)
            sawAccount = waitForAccount(at: file) != nil
            guard sawAccount else { return }
            for _ in 0..<500 {
                guard let text = try? String(contentsOf: file, encoding: .utf8) else {
                    malformed += 1
                    continue
                }
                sampled += 1
                let fields = accountFields(text)
                if fields["flush-sequence"] == nil || fields["stream"] == nil {
                    malformed += 1
                }
                usleep(1_000)
            }
        }

        #expect(sawAccount && sampled > 0)
        #expect(malformed == 0, "atomic replacement exposes no missing or torn account")
    }

//: @use-case:monitor.the_flusher_publishes_its_own_liveness
    @Test func `the account carries exactly the decided vocabulary`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("account-fields-pids")
        defer {
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }
        var account: String?

        _ = try run("account-fields", worker: """
        printf '%s\n' "$$" > '\(pids)'
        printf 'accounted-bytes'
        sleep 2
        """, finish: .cancel) { id, records, _, _ in
            account = waitForAccount(
                at: live("stdout.account", id: id, records: records))
        }

        let fields = account.map(accountFields) ?? [:]
        let keys = Set(fields.keys)
        // `mirror-heartbeat` joins the vocabulary rather than riding on an
        // existing field. `flush-sequence` means one thing — the channel's read
        // actually moved — and a reader downstream tells a wedged flusher from a
        // quiet worker only if those two facts stay apart. The subset guard below
        // is the reason this is an EXTENSION and not a loosening: the account is
        // still a closed set, and a build may still invent nothing.
        let required: Set<String> = [
            "bytes-read", "mirror-bytes", "mirror-gap-bytes", "mirror-generation",
            "flush-sequence", "last-arrival-flush", "stream", "mirror-heartbeat",
        ]
        #expect(required.isSubset(of: keys))
        #expect(keys.isSubset(of: required.union(["mirror-gap-at"])),
                "an account may repeat mirror-gap-at and may invent no other field")
    }

    /// The flusher's OWN liveness, published on a beat of its own.
    ///
    /// Every field beside it moves only when a worker moves, so a mirror whose
    /// flusher has wedged and a worker that simply has not written a byte yet
    /// produce a byte-identical account — and there is no reader anywhere that
    /// can tell them apart from it. Measured live: a healthy dispatch was
    /// reported as a stalled mirror once a minute for nine minutes on exactly
    /// that ambiguity.
    ///
    /// So the flusher publishes every second whatever the worker did, on BOTH
    /// channels, and `mirror-heartbeat` counts the publications. Two properties
    /// are load-bearing together and neither is enough alone:
    ///
    ///   * the heartbeat MOVES with no bytes at all, which is what makes "the
    ///     flusher is running" observable,
    ///   * `flush-sequence` DOES NOT, which is what keeps "the worker wrote
    ///     something" a separate fact — a heartbeat folded into it would report
    ///     a wedged flusher as a busy one, and the stall canary in
    ///     `MonitorOutputJourney` is the proof that it would.
    @Test func `the flusher publishes a heartbeat while the worker writes nothing`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("heartbeat-pids")
        defer {
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }
        var first: String?
        var second: String?
        var errorAccount: String?

        _ = try run("heartbeat", worker: """
        printf '%s\n' "$$" > '\(pids)'
        sleep 8
        """, finish: .cancel) { id, records, _, _ in
            let file = live("stdout.account", id: id, records: records)
            first = waitForAccount(at: file, for: 4)
            let deadline = Date().addingTimeInterval(3)
            while Date() < deadline { usleep(50_000) }
            second = try? String(contentsOf: file, encoding: .utf8)
            errorAccount = try? String(
                contentsOf: live("stderr.account", id: id, records: records), encoding: .utf8)
        }

        let before = accountFields(try #require(first, """
            an account must exist for a worker that has written nothing, or its \
            absence is the only evidence a reader has and it is unreadable
            """))
        let after = accountFields(try #require(second, "the account must still be there"))

        #expect(before["bytes-read"]?.last == "0" && after["bytes-read"]?.last == "0",
                "the fixture must write nothing at all")
        let beat = (Int(before["mirror-heartbeat"]?.last ?? ""),
                    Int(after["mirror-heartbeat"]?.last ?? ""))
        let beforeBeat = try #require(beat.0, "the account must carry a heartbeat")
        let afterBeat = try #require(beat.1)
        #expect(afterBeat > beforeBeat, """
            the heartbeat must advance on its own beat — over roughly three \
            seconds it went \(beforeBeat) -> \(afterBeat)
            """)
        #expect(before["flush-sequence"]?.last == after["flush-sequence"]?.last, """
            `flush-sequence` still means the channel's read moved and nothing \
            else; a heartbeat riding on it would report a wedged flusher as busy
            """)
        #expect(errorAccount != nil, """
            both channels are published on the beat: a monitor cannot report a \
            worker that speaks only on stderr from an account that never exists
            """)
    }

//: @use-case:end monitor.the_flusher_publishes_its_own_liveness

    @Test(arguments: manifestCases)
    func `the live and sealed byte accounts agree at seal`(_ sample: ManifestCase) throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("manifest-\(sample.bytes)-pids")
        defer {
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }
        var id = ""
        var records: URL?
        var liveAccount: String?

        _ = try run("manifest-\(sample.bytes)", worker: """
        printf '%s\n' "$$" > '\(pids)'
        dd if=/dev/zero bs=1 count=\(sample.bytes) 2>/dev/null
        sleep 2
        """, finish: .settle) { dispatch, root, _, _ in
            id = dispatch
            records = root
            liveAccount = waitForAccount(
                at: live("stdout.account", id: dispatch, records: root),
                bytesRead: sample.bytes)
        }

        let sealed = records.flatMap { sealedStandardOutput(id: id, records: $0) }
        let sealedRead = (sealed?.manifest["stdout"] as? [String: Any])?["bytesRead"] as? Int
        let mirroredRead = liveAccount.map(accountFields)?["bytes-read"]?.last.flatMap(Int.init)
        #expect(mirroredRead == sample.bytes)
        #expect(sealedRead == sample.bytes)
        #expect(mirroredRead == sealedRead)
    }

    @Test func `an early mirror window and the sealed tail remain distinct artefacts`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("windows-pids")
        defer {
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }
        var id = ""
        var records: URL?
        var early: Data?

        _ = try run("windows", worker: """
        printf '%s\n' "$$" > '\(pids)'
        dd if=/dev/zero bs=524288 count=1 2>/dev/null | tr '\\000' 'A'
        sleep 2
        dd if=/dev/zero bs=1048576 count=2 2>/dev/null | tr '\\000' 'B'
        """, finish: .settle) { dispatch, root, _, _ in
            id = dispatch
            records = root
            early = waitForData(at: live("stdout", id: dispatch, records: root),
                                atLeast: 524_288)
        }

        let sealed = records.flatMap { sealedStandardOutput(id: id, records: $0) }?.bytes
        #expect(early?.count == 524_288 && early?.allSatisfy { $0 == UInt8(ascii: "A") } == true)
        #expect(sealed?.count == 1 << 20
                && sealed?.allSatisfy { $0 == UInt8(ascii: "B") } == true)
        #expect(early != sealed, "the mirror is a head and the seal is a tail")
    }

    @Test func `the mirror grows even though no monitor process ever attaches`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("unattached-pids")
        defer {
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }
        var first = 0
        var later = 0

        _ = try run("unattached", worker: """
        printf '%s\n' "$$" > '\(pids)'
        printf 'first-window'
        sleep 1
        printf 'second-window'
        sleep 2
        """, finish: .cancel) { id, records, _, _ in
            let file = live("stdout", id: id, records: records)
            first = waitForData(at: file)?.count ?? 0
            let deadline = Date().addingTimeInterval(2)
            while Date() < deadline, later <= first {
                later = (try? Data(contentsOf: file).count) ?? 0
                usleep(5_000)
            }
        }

        #expect(first > 0)
        #expect(later > first, "attachment is never a gate on the writer")
    }

    @Test func `seal removes the live directory after proving it existed`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("remove-live-pids")
        defer {
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }
        var directory: URL?
        var existedWhileLive = false

        _ = try run("remove-live", worker: """
        printf '%s\n' "$$" > '\(pids)'
        printf 'temporary-live-bytes'
        sleep 2
        """, finish: .settle) { id, records, _, _ in
            let file = live("stdout", id: id, records: records)
            existedWhileLive = waitForData(at: file) != nil
            directory = file.deletingLastPathComponent()
        }

        #expect(existedWhileLive, "absence after seal proves cleanup only if live existed first")
        #expect(directory.map { !FileManager.default.fileExists(atPath: $0.path) } == true)
    }

    @Test func `seal removes the token index after proving it resolved while live`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("remove-token-pids")
        defer {
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }
        var index: URL?
        var resolvedWhileLive = false

        _ = try run("remove-token", worker: """
        printf '%s\n' "$$" > '\(pids)'
        printf 'indexed-live-bytes'
        sleep 2
        """, finish: .settle) { _, records, rendering, _ in
            if let token = monitorToken(in: rendering) {
                index = records.appendingPathComponent(".monitors").appendingPathComponent(token)
                resolvedWhileLive = index.map {
                    FileManager.default.fileExists(atPath: $0.path)
                } == true
            }
        }

        #expect(resolvedWhileLive)
        #expect(index.map { !FileManager.default.fileExists(atPath: $0.path) } == true)
    }

    @Test func `a startup sweep leaves a mirror whose owner still holds its lease`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("live-owner-pids")
        defer {
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }
        var existedBefore = false
        var existedAfter = false
        var secondServerAnswered = false

        _ = try run("live-owner", worker: """
        printf '%s\n' "$$" > '\(pids)'
        printf 'owned-live-bytes'
        sleep 3
        """, finish: .cancel) { id, records, _, environment in
            let file = live("stdout", id: id, records: records)
            existedBefore = waitForData(at: file) != nil
            secondServerAnswered = (try? ask([.initialize, .initialized],
                                             environment: environment)[1]) != nil
            existedAfter = FileManager.default.fileExists(atPath: file.path)
        }

        #expect(existedBefore)
        #expect(secondServerAnswered, "the second server must actually run the startup sweep")
        #expect(existedAfter, "a sweep may leak; it may never take a live owner's mirror")
    }
}
