import Darwin
import Foundation

/// The per-dispatch, append-only view of a running capture. Its queue is
/// deliberately outside the guardian: descriptor delivery must only append to
/// the ring, never wait for disk.
final class LiveMirror: @unchecked Sendable {
    private final class Channel: @unchecked Sendable {
        let name: String
        let ring: CaptureRing
        /// How far this mirror has published, in the bytes the ring PRODUCES.
        var cursor: UInt64 = 0
        var gap: UInt64 = 0
        var generation = 0
        var bytes = 0
        /// What the worker WROTE, raw, as the ring counted it off the
        /// descriptor. Its own number rather than the cursor, because redaction
        /// separates the two: the cursor is a position in what may be published
        /// yet, and publishing it under this name would report a hold-back as
        /// bytes that never arrived.
        var bytesRead: UInt64 = 0
        /// How many times THIS channel's read moved. On the channel rather than
        /// on the mirror, because that is the whole of what the number means:
        /// it is published as both `flush-sequence` and `last-arrival-flush`,
        /// and a mirror-wide counter reports one channel's arrivals in the
        /// other's account. A reader asking whether stderr has gone quiet would
        /// be reading a number stdout wrote — measured, on a channel whose own
        /// `bytes-read` was `0`.
        var sequence: UInt64 = 0

        /// `alreadyMirrored` is what a PREVIOUS mirror over this same directory
        /// left in this channel's file.
        ///
        /// It is zero for every dispatch that runs as one process, which is
        /// nearly all of them. A conversation running one process per turn gets
        /// a new mirror per turn over one directory, and `append` seeks to the
        /// end — so the bytes accumulate correctly while a counter starting
        /// again at zero would publish `mirror-bytes` going BACKWARDS at every
        /// turn boundary, in the one field a reader uses to decide whether a
        /// worker has gone quiet.
        init(_ name: String, _ ring: CaptureRing, alreadyMirrored: Int) {
            self.name = name
            self.ring = ring
            bytes = alreadyMirrored
        }
    }

    private let directory: URL
    private let bound: Int
    private let queue = DispatchQueue(label: "cowork.live-mirror", qos: .utility)
    private let channels: [Channel]
    private var timer: DispatchSourceTimer?
    /// The one-second beat. A SECOND source on the SAME serial queue, which is
    /// the whole of what makes it evidence: a flusher wedged inside `append`
    /// holds this queue, so the beat cannot fire either and its silence is the
    /// stall itself rather than a report about one.
    private var pulse: DispatchSourceTimer?
    /// Every publication this mirror has made — the beat and a real flush
    /// alike. Its own counter rather than a second meaning loaded onto
    /// `flush-sequence`, because a reader tells a wedged flusher from a worker
    /// that has simply written nothing only while those two facts stay apart:
    /// `flush-sequence` still moves when and only when a channel's read moved.
    private var heartbeat: UInt64 = 0

    init?(directory: URL, bound: Int, output: CaptureRing, errors: CaptureRing) {
        guard bound > 0 else { return nil }
        self.directory = directory
        self.bound = bound
        channels = [Channel("stdout", output,
                            alreadyMirrored: Self.mirrored("stdout", under: directory)),
                    Channel("stderr", errors,
                            alreadyMirrored: Self.mirrored("stderr", under: directory))]
    }

    /// What a previous mirror over this directory already wrote for one
    /// channel. Zero when there is no file, which is the ordinary case.
    private static func mirrored(_ channel: String, under directory: URL) -> Int {
        let file = directory.appendingPathComponent(channel).path
        let size = (try? FileManager.default.attributesOfItem(atPath: file)[.size]) as? Int
        return size ?? 0
    }

    func start() {
        queue.async {
            guard (try? FileManager.default.createDirectory(at: self.directory,
                                                            withIntermediateDirectories: true)) != nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(5))
            timer.setEventHandler { self.flush() }
            self.timer = timer
            timer.resume()

            // Published whatever the worker did, on BOTH channels. Every other
            // field in the account moves only when a worker moves, so a mirror
            // whose flusher has wedged and a worker that has not written a byte
            // yet produce a byte-identical account — and no reader anywhere can
            // tell those apart from it. Measured live: a healthy dispatch was
            // called a stalled mirror once a minute for nine minutes on exactly
            // that ambiguity.
            let pulse = DispatchSource.makeTimerSource(queue: self.queue)
            pulse.schedule(deadline: .now(), repeating: .seconds(1))
            pulse.setEventHandler { self.beat() }
            self.pulse = pulse
            pulse.resume()
        }
    }

    func stop() {
        queue.sync { timer?.cancel(); timer = nil; pulse?.cancel(); pulse = nil; flush() }
    }

    /// One beat: both accounts republished, no cursor touched. `stderr.account`
    /// exists from the first beat even for a worker that never writes a
    /// diagnostic, because a reader cannot report the channel it has no file
    /// for.
    private func beat() {
        for channel in channels { publish(channel) }
    }

    private func flush() {
        for channel in channels {
            let read = channel.ring.read(since: channel.cursor)
            // Bytes that ARRIVED are news even when none of them may be
            // published yet: a delivery held back in full so that a pattern
            // spanning it can still be matched must still move the account, or
            // the mirror would report the worker as having gone quiet.
            guard read.cursor != channel.cursor || read.gap > 0
                    || read.bytesRead != channel.bytesRead else { continue }
            channel.cursor = read.cursor
            channel.bytesRead = read.bytesRead
            channel.gap += read.gap
            if !read.bytes.isEmpty { append(read.bytes, to: channel) }
            channel.sequence &+= 1
            publish(channel)
        }
    }

    private func append(_ data: Data, to channel: Channel) {
        let file = directory.appendingPathComponent(channel.name)
        if !FileManager.default.fileExists(atPath: file.path) {
            FileManager.default.createFile(atPath: file.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: file) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
        channel.bytes += data.count
        if channel.generation == 0, channel.bytes >= bound / 2 {
            let old = directory.appendingPathComponent("\(channel.name).0")
            try? FileManager.default.removeItem(at: old)
            try? FileManager.default.copyItem(at: file, to: old)
            channel.generation += 1
        }
    }

    private func publish(_ channel: Channel) {
        heartbeat &+= 1
        let text = ["bytes-read: \(channel.bytesRead)", "mirror-bytes: \(channel.bytes)",
                    "mirror-gap-bytes: \(channel.gap)", "mirror-generation: \(channel.generation)",
                    "flush-sequence: \(channel.sequence)",
                    "last-arrival-flush: \(channel.sequence)",
                    "mirror-heartbeat: \(heartbeat)",
                    "stream: live", ""].joined(separator: "\n")
        let account = directory.appendingPathComponent("\(channel.name).account")
        let temporary = directory.appendingPathComponent(".\(channel.name).account.\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: temporary.path, contents: Data(text.utf8)) else { return }
        _ = temporary.path.withCString { source in account.path.withCString { destination in rename(source, destination) } }
    }
}

public enum MonitorDirective {
    public static func token(for id: DispatchID) -> String {
        let encoded = id.value.unicodeScalars.map { String($0.value, radix: 36) }.joined()
        return String((encoded + String(repeating: "M", count: 24)).prefix(24))
    }

    /// The command to run, and beside it the form that takes a clock.
    ///
    /// The UNBOUNDED form is the one on `monitor: `, and that is the change:
    /// the single command cowork hands an agent used to stop watching after a
    /// minute and return zero, which is the same answer it gives for work that
    /// succeeded. The default is now the form whose exit means something.
    ///
    /// The bounded form is NAMED rather than deleted — a caller with its own
    /// deadline still needs it, and a form nothing mentions is a form nobody
    /// finds — but it goes on a key of its own. Two `monitor: ` lines would be
    /// two commands where every reader here expects one, and each of them takes
    /// the first match.
    /// `nil` WHEN THERE IS NOTHING TO WATCH, and that is the whole of the
    /// change. A minted command is cowork telling an agent to run something, so
    /// it is a claim — and cowork does not instruct a caller to run what it has
    /// established cannot work. Measured against the built binary: the command
    /// minted for an endpoint dispatch produced zero bytes and exited 66.
    ///
    /// The question asked is the only one that decides it: does
    /// `.monitors/<token>` resolve? `Registry.prepareLiveMirror` is what writes
    /// that file and it is reached on the process path alone, so an endpoint
    /// dispatch never has one. It also closes a second hole nobody staged —
    /// `removeLiveArtifacts` deletes the token at settlement, so a dispatch that
    /// ended between its launch and its reply would otherwise be handed a
    /// command that was dead before it was written.
    ///
    /// Asked through `resolving(token:under:)`, the same predicate `run` uses
    /// against the same root. That is what makes the mint and the command
    /// unable to disagree: a gate of its own here could say yes to a command
    /// that then says no, which is the defect wearing different clothes.
    public static func rendered(for id: DispatchID) -> String? {
        commands(for: id).map { "monitor: \($0.watch)\nmonitor-bound: \($0.bounded)" }
    }

    /// The same directive as answer ENTRIES, so a reply that carries it states
    /// it once and has both views of it.
    ///
    /// Empty when there is nothing to watch — the same `nil` `rendered` answers
    /// with, and for the same reason: a minted command is cowork telling an
    /// agent to run something, and it does not instruct a caller to run what it
    /// has established cannot work.
    /// `session` is the lineage root `dispatch_list scope: session` filters on,
    /// where the caller has one. It mints a THIRD key rather than replacing
    /// `monitor:`, and the choice is deliberate: the per-worker command is the
    /// right one while there is one worker, every reader written against this
    /// reply takes the first `monitor: ` line it finds, and a session command in
    /// that position would silently change what those readers watch. The
    /// session-wide command is worth more the moment there are two workers, so
    /// it is offered beside rather than instead.
    public static func entries(for id: DispatchID,
                               session: String? = nil) -> [Answer.Entry] {
        guard let commands = commands(for: id) else { return [] }
        var entries: [Answer.Entry] = [.field("monitor", .exact(commands.watch)),
                                       .field("monitor-bound", .exact(commands.bounded))]
        if let session, let watching = sessionCommand(session) {
            entries.append(.field("monitor-session", .exact(watching)))
        }
        return entries
    }

    /// The command that watches EVERY dispatch this session started, or `nil`
    /// when there is no session to name. Built from the same executable and the
    /// same root the per-worker command is, so the two cannot point at different
    /// stores.
    public static func sessionCommand(_ session: String) -> String? {
        guard !session.isEmpty, !session.contains(where: { $0 == "'" || $0 == "\n" }) else {
            return nil
        }
        let (executable, root) = whereWeAre()
        return "'\(executable)' monitor --session '\(session)' --records '\(root)'"
    }

    /// The executable that is running and the records root it reads, in the one
    /// place both commands take them from.
    private static func whereWeAre() -> (executable: String, root: String) {
        (ProcessInfo.processInfo.arguments.first ?? "cowork",
         ProcessInfo.processInfo.environment["COWORK_RECORDS"]
             ?? FileManager.default.homeDirectoryForCurrentUser
                 .appendingPathComponent(".cowork/dispatches").path)
    }

    /// The one derivation both spellings read. Two of them would be two
    /// commands a caller could be handed by two surfaces, and only one of them
    /// would have been tested.
    private static func commands(for id: DispatchID) -> (watch: String, bounded: String)? {
        let (executable, root) = whereWeAre()
        let token = token(for: id)
        guard resolving(token: token, under: URL(fileURLWithPath: root)) != nil else { return nil }
        let command = "'\(executable)' monitor \(token) --records '\(root)'"
        return (command, command + " --for 60s")
    }

    /// Which dispatch a token names, or `nil` when it names none.
    ///
    /// ONE PREDICATE, read by the mint and by the command. An unreadable file
    /// and a file holding nothing but whitespace are the same answer, because
    /// both leave the monitor with no identifier to open a record with.
    private static func resolving(token: String, under root: URL) -> String? {
        let index = root.appendingPathComponent(".monitors").appendingPathComponent(token)
        guard let named = try? String(contentsOf: index, encoding: .utf8) else { return nil }
        let identifier = named.trimmingCharacters(in: .whitespacesAndNewlines)
        return identifier.isEmpty ? nil : identifier
    }

    public static func run(arguments: [String]) -> Int32 {
        guard case let .invocation(asked) = MonitorInvocation.parse(arguments) else { return 64 }
        return run(asked)
    }

    /// The command, already decided. The binary arrives here through the
    /// declared verb, which has said its own usage fault out loud before this
    /// is reached; `run(arguments:)` above is the same path for a caller holding
    /// only words.
    public static func run(_ asked: MonitorInvocation) -> Int32 {

        let root = URL(fileURLWithPath: asked.root)
        var ids: [DispatchID] = []
        for token in asked.tokens {
            guard let identifier = resolving(token: token, under: root) else {
                // SAID, not silent — and said on STDOUT.
                //
                // Which descriptor is not a detail. Line one of this stream is
                // the only line a reader may take as cowork speaking, and a
                // reader capturing this command is capturing its stdout; a
                // diagnostic on the other descriptor is one most callers never
                // see. Measured: written to stderr, the row requiring this line
                // found not one byte — the exact silence it exists to forbid.
                //
                // An index that exists but holds nothing is the same fault as
                // one that does not exist: in both, this token names nothing to
                // watch. ONE bad token refuses the WHOLE command, because a
                // caller who named four dispatches and is watching three has
                // been told nothing about the fourth by a stream that started.
                standardOutputLine(
                    "monitor: no dispatch is indexed under this token — it names nothing to watch: "
                    + "\(HostileScalars.escaping(token)) under \(root.path)")
                return 66
            }
            ids.append(DispatchID(value: identifier))
        }

        return Monitor(root: root, ids: ids, session: asked.session, naming: asked.naming,
                       bound: asked.bound, every: asked.every, include: asked.include,
                       emit: asked.emit).observe()
    }

    /// One line on the descriptor a caller of this command is capturing.
    private static func standardOutputLine(_ text: String) {
        FileHandle.standardOutput.write(Data((text + "\n").utf8))
    }

    /// The command deliberately has one narrow duration spelling: it is a
    /// bound supplied by cowork, never a human-facing duration parser.
    private static func duration(_ text: String) -> TimeInterval? {
        guard text.last == "s", let seconds = Double(text.dropLast()), seconds >= 0 else { return nil }
        return seconds
    }
}


/// What one reading of a record tells a monitor to do next.
///
/// A VALUE, decided outside the loop, and that is the whole reason it exists.
/// The rule it carries — a terminal dispatch whose capture has NOT settled is
/// still watched, and states no mirror facts while it waits — was unreachable
/// from any test that drives the loop: the window between terminal and settled
/// is about 25ms against a 100ms poll, so a loop-level test observes it
/// approximately never. Removing the rule from the loop reddened nothing.
/// Measured, which is how it was found.
///
/// A fixture that forced the window open would have to wedge the settle path
/// for a minute inside a 25ms gap — racier than the defect it guards, and a
/// test whose own flakiness is the loudest thing about it teaches a reader to
/// ignore it. So the decision moves to where a table can state every case and
/// the clock is not a participant. The loop keeps its 100ms poll; only the
/// judgement left it.
enum MonitorReading: Equatable {
    /// Keep watching. `statingMirrorFacts` is false once the ending is in
    /// sight: `Registry.settleEvidence` deletes `live/` outright, so from that
    /// moment there is no account to read, and a monitor still reporting on one
    /// would raise an alarm about cowork's plumbing at the exact moment
    /// everything went right.
    case watch(statingMirrorFacts: Bool)
    /// Leave, with the status a shell sees.
    case finish(Int32)

    /// The only three shapes a reading can have, and each one's answer.
    ///
    /// `verdict` is what the record carries, which is `nil` until the last step
    /// writes one. A terminal, settled dispatch with no verdict at all did not
    /// succeed — nothing established that it did — so it leaves as 1 rather than
    /// as the code that means it worked.
    static func of(state: DispatchState, settlement: Settlement,
                   verdict: DispatchState?) -> MonitorReading {
        guard state.isTerminal else { return .watch(statingMirrorFacts: true) }
        // SETTLED is `!= pending` and never `== complete`.
        // `FileSystemDispatchRecords.record(_:)` downgrades a complete
        // settlement to `persistence_uncertain` on any read whose durability it
        // cannot prove, so a monitor holding out for `complete` holds out for
        // ever.
        guard settlement != .pending else { return .watch(statingMirrorFacts: false) }
        return .finish(verdict == .succeeded ? 0 : 1)
    }
}

/// An argv monitor only reads already-durable facts. In particular it never
/// renders a record: records contain task, standing prose and declared reasons,
/// each of which is worker or caller text rather than cowork's own voice.
///
/// It watches to the ENDING and its exit is the "work done" signal. Unbounded
/// is the default; `--for` survives as an opt-in for a caller that cannot
/// block. Terminal is not enough to leave on: `containment` and `settlement`
/// are only truthful at the last step — measured on a real run the window
/// between them is about 25ms wide — so a monitor that returned on the first
/// terminal state structurally could not report either, and sent its caller to
/// an answer that was not readable yet.
private struct Monitor {
    /// What one channel's account said, at one moment.
    private struct Account {
        let bytesRead: UInt64
        /// Publications this mirror has made, the beat and a real flush alike.
        /// `nil` for an account written before the beat existed, which is
        /// UNKNOWN and never frozen: a missing field must not resurrect the
        /// alarm this whole change exists to end.
        let heartbeat: UInt64?
    }

    /// Both channels as one observation, because "the worker has gone quiet" is
    /// a claim about a dispatch and not about a descriptor. Diagnostics,
    /// progress bars and provider chatter all land on stderr, so a reader
    /// watching stdout alone calls the commonest shape of a live worker silent
    /// for its whole run.
    private struct Reading {
        let stdout: Account?
        let stderr: Account?

        var present: Bool { stdout != nil || stderr != nil }
        var bytes: UInt64 { (stdout?.bytesRead ?? 0) + (stderr?.bytesRead ?? 0) }
        /// One counter is published into both accounts, so the later of the two
        /// is the most recent beat either channel witnessed.
        var heartbeat: UInt64? { [stdout?.heartbeat, stderr?.heartbeat].compactMap { $0 }.max() }
    }

    /// EVERYTHING ONE WATCHED DISPATCH REMEMBERS, and the reason it is a type.
    ///
    /// One monitor used to watch one worker, so its whole memory could live in
    /// local variables of one loop. A monitor over several — which is what an
    /// agent running five lanes actually needs — would otherwise share one
    /// `announcedArrival`, one `quietSince` and one message cursor between
    /// workers, and every one of those is a claim about a particular dispatch.
    /// Sharing them does not produce an error; it produces a stream that says
    /// confident, wrong things about which worker went quiet.
    private final class Watch {
        let id: DispatchID
        var observedState: DispatchState?
        var terminalSeen = false
        var finished = false
        /// Every mirror fact is measured from when THIS monitor started looking
        /// at THIS dispatch. A silence it did not watch is a silence it may not
        /// claim.
        var lastHeartbeat: UInt64?
        var heartbeatMovedAt: Date
        var sawEmptyMirror = false
        var announcedArrival = false
        var quietSince: [String: (bytes: UInt64, since: Date)] = [:]
        var nextProgress: Date
        /// How many of the worker's messages this stream has already carried.
        ///
        /// A COUNT into an append-only journal, not a re-read of the last few.
        /// `WorkerConversation` renders the most recent ten because a status is
        /// a snapshot; a stream is not, and a worker that said twelve things
        /// between two polls must not have two of them silently dropped.
        var saidSoFar = 0
        /// The question this stream has already put in front of the reader.
        /// Stated once: the journal keeps answering `pending` with the same
        /// question every 100ms until somebody replies, and a stream repeating
        /// it ten times a second is a stream nobody can read.
        var announcedQuestion: Int?

        init(id: DispatchID, at moment: Date, progressEvery every: TimeInterval) {
            self.id = id
            heartbeatMovedAt = moment
            nextProgress = moment.addingTimeInterval(every)
        }
    }

    let root: URL
    /// The dispatches named on the command line. Empty exactly under a session
    /// watch, which discovers them instead.
    let ids: [DispatchID]
    /// The lineage root of the session whose work is being watched, or `nil`.
    let session: String?
    /// Whether every line names the dispatch it is about. False for the
    /// single-dispatch command, whose bytes are what shipped.
    let naming: Bool
    let bound: TimeInterval?
    /// How often progress is stated. A minute is right for a durable log and far
    /// too slow for anything with a person in front of it, so it is a knob rather
    /// than a constant — but the DEFAULT is the minute this command shipped with,
    /// because every reader of this stream today was written against it.
    let every: TimeInterval
    let include: Set<MonitorFact>
    let emit: MonitorEncoding

    /// What a shell sees when a bounded watch ended because a worker asked its
    /// caller something.
    ///
    /// Its OWN code, and neither `0` nor the bound's `75`. Zero is what work
    /// that succeeded returns and a caller branches on it; `75` says the clock
    /// ran out, which is the one thing that did not happen. A backgrounded
    /// monitor exists to wake an agent, and the status is how it says what it
    /// woke it for.
    static let askedOfYou: Int32 = 76

    init(root: URL, ids: [DispatchID], session: String? = nil, naming: Bool = false,
         bound: TimeInterval?, every: TimeInterval = 60,
         include: Set<MonitorFact> = MonitorFact.progress, emit: MonitorEncoding = .text) {
        self.root = root
        self.ids = ids
        self.session = session
        self.naming = naming
        self.bound = bound
        self.every = every
        self.include = include
        self.emit = emit
    }

    init(root: URL, id: DispatchID, bound: TimeInterval?, every: TimeInterval = 60,
         include: Set<MonitorFact> = MonitorFact.progress, emit: MonitorEncoding = .text) {
        self.init(root: root, ids: [id], session: nil, naming: false, bound: bound,
                  every: every, include: include, emit: emit)
    }

    /// One object, one line, keys sorted so two runs of the same facts are two
    /// identical lines.
    private static func object(_ fields: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: fields,
                                                     options: [.sortedKeys]),
              let encoded = String(data: data, encoding: .utf8) else { return "{}" }
        return encoded
    }

    /// The MCP call that answers one worker's question, minted whole.
    ///
    /// `Status` deliberately mints no call here and states a REQUIREMENT
    /// instead, on the ground that a half-composed call is worse than none
    /// because a model will send it. This stream mints one anyway, and the
    /// difference is the reader: a status is read by an agent that is already
    /// holding the identifier and the number, while this stream is read by a
    /// shell — often in a scrollback, often minutes later — and a caller that
    /// has to reconstruct the call from three lines is a caller that reconstructs
    /// it wrong. The one field cowork cannot know is named as what it is rather
    /// than filled in, so nothing here can be sent unread and still say
    /// something cowork made up.
    static func answering(_ id: DispatchID, question number: Int) -> String {
        let head = #"{"tool":"\#(CoworkTool.reply.name)","arguments":{"id":"\#(quoted(id.value))","#
        let tail = #""answers_question":\#(number),"message":"<your answer — cowork has no basis to compose one>"}}"#
        return head + tail
    }

    /// One JSON string's contents, in the grammar `Status.call` uses.
    private static func quoted(_ text: String) -> String {
        var escaped = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": escaped += #"\""#
            case "\\": escaped += #"\\"#
            case "\n": escaped += #"\n"#
            case "\r": escaped += #"\r"#
            case "\t": escaped += #"\t"#
            case let other where other.value < 0x20:
                escaped += #"\u"# + String(format: "%04X", other.value)
            case let other: escaped.unicodeScalars.append(other)
            }
        }
        return escaped
    }

    func observe() -> Int32 {
        let store: FileSystemDispatchRecords
        do {
            store = try FileSystemDispatchRecords(openingExistingRoot: root)
        } catch {
            line("monitor: records root unavailable: \(root.path)")
            return 66
        }

        // LINE ONE, unprefixed. It is the control region: the only line in this
        // stream a reader may take as cowork instructing them, and everything
        // below it is dated evidence.
        //
        // The path is ESCAPED, and this line is why the profile matters rather
        // than a place it happens to apply. The identifier is a path COMPONENT
        // here, so a control scalar inside it lands in the one line that tells a
        // reader never to filter this stream — the worst position in the file
        // for a forged line to appear. Ordinary text passes through
        // `HostileScalars.escaping` untouched, so this line stays byte-identical
        // for every identifier that is one.
        //
        // WHAT THE WORKER SAID IS NAMED HERE for the reason endings are: a
        // reader that filters this stream can lose a message or a question, and
        // a question lost is a worker stopped for ever on a parent that never
        // learned it was being asked.
        // The mirror this watch reads, where there is ONE of them. A session
        // watch names none: its dispatches are discovered rather than given, so
        // any single path here would be a path to a file that may not exist, in
        // the one line a reader is told to trust.
        let stream = ids.count == 1
            ? HostileScalars.escaping(root.appendingPathComponent(ids[0].value)
                .appendingPathComponent("live").appendingPathComponent("stdout").path)
            : "per dispatch, under \(HostileScalars.escaping(root.path))/<id>/live/"
        let note = "transitions include every terminal state; what the worker says "
            + "(worker-message) and what it asks (worker-question) are events here the "
            + "moment they land, and a question ends a bounded watch with \(Self.askedOfYou); "
            + "progress is at most once a minute; do not filter this stream or an ending can be lost"
        switch emit {
        case .text:
            line("monitor: \(note); stream: \(stream)")
        case .jsonl:
            // The SAME control statement, as an object. A consumer that parses
            // objects still has to be told the one thing this line exists to
            // say — that filtering this stream can lose an ending — and telling
            // it only the humans would be telling the wrong reader.
            line(Self.object([
                "event": "monitor", "stream": stream,
                "every": every, "emit": MonitorEncoding.jsonl.rawValue,
                "include": include.map(\.rawValue).sorted(),
                "note": note,
            ]))
        }

        let start = Date()
        /// One statement, in whichever encoding was asked for.
        ///
        /// ONE CONSTRUCTION SITE, TWO RENDERINGS, and that is the whole point of
        /// the shape: the prose and the object are built from the same call, so
        /// a fact stated in one and missing from the other is not expressible.
        /// Two independent emitters would be two vocabularies with nothing
        /// holding them together, and they would drift the first time either was
        /// edited alone.
        ///
        /// `fact` is the PROGRESS class this belongs to, and `nil` means no
        /// selection can silence it. Every ending, verdict, fault, what a worker
        /// said, what it asked, and the demand a waiting worker makes of its
        /// caller passes `nil` — a reader who asked for less asked for less
        /// PROGRESS, never for less of a worker's own words.
        ///
        /// `about` is the dispatch the statement concerns, and it is rendered
        /// only under `naming` — one named dispatch says nothing extra, so the
        /// single-worker command's bytes are what they always were.
        func say(_ text: String, about: DispatchID? = nil, fact: MonitorFact? = nil,
                 json: [String: Any] = [:], at moment: Date = Date()) {
            if let fact, !include.contains(fact) { return }
            let elapsed = max(0, moment.timeIntervalSince(start))
            switch emit {
            case .text:
                let seconds = Int(elapsed)
                let body = naming ? about.map {
                    "[\(HostileScalars.escaping($0.value))] \(text)"
                } ?? text : text
                line(String(format: "t+%02d:%02d ", seconds / 60, seconds % 60) + body)
            case .jsonl:
                // The event NAME is the key the prose already leads with, so the
                // two encodings cannot disagree about what happened — only about
                // how it reads. A statement carrying no key is its own event.
                let key = text.firstIndex(of: ":").map { String(text[text.startIndex..<$0]) } ?? text
                var object: [String: Any] = json
                object["t"] = (elapsed * 10).rounded() / 10
                object["event"] = key
                // The dispatch, in EVERY object of a stream that carries more
                // than one. A consumer joining lines to workers cannot do it
                // from a key that is there for some events and not others.
                if naming, let about { object["id"] = HostileScalars.escaping(about.value) }
                guard let data = try? JSONSerialization.data(withJSONObject: object,
                                                             options: [.sortedKeys]),
                      let encoded = String(data: data, encoding: .utf8) else { return }
                line(encoded)
            }
        }

        var watches: [Watch] = []
        var seen: Set<String> = []
        /// The header for one dispatch, said once, when it joins the stream.
        func open(_ id: DispatchID, at moment: Date) -> Watch? {
            // ESCAPED, like every other rendering of this value. The identifier
            // is resolved from `.monitors/<token>` — a FILE — so it is
            // caller-supplied in exactly the way a backend name is, and this
            // site is reached precisely when the record cannot be read, which is
            // the state a planted identifier produces.
            guard let opening = try? store.record(id) else {
                say("record unavailable: \(HostileScalars.escaping(id.value))",
                    about: id, at: moment)
                return nil
            }
            // THE HEADER, and its keys are a CLOSED set on purpose. This command
            // opens the records root and never the configuration, so it cannot
            // know whether a backend streams, emits JSON, or goes quiet for
            // minutes at a time. A helpful sentence about any of that would be
            // cowork stating something it never established.
            say("dispatch: \(HostileScalars.escaping(id.value))", about: id,
                json: ["id": HostileScalars.escaping(id.value)], at: moment)
            say("backend: \(HostileScalars.escaping(opening.backend))", about: id,
                json: ["backend": HostileScalars.escaping(opening.backend)], at: moment)
            say("bound: \(boundStated)", about: id, json: ["bound": boundStated], at: moment)
            let watch = Watch(id: id, at: moment, progressEvery: every)
            watches.append(watch)
            seen.insert(id.value)
            return watch
        }

        for id in ids {
            guard open(id, at: start) != nil else { return 66 }
        }
        if session != nil {
            // A SESSION WITH NO WORK YET IS NOT A FAULT. An agent that starts the
            // session watch before its first dispatch would otherwise be told
            // there is nothing to watch by a command whose whole job is to be
            // running when the first worker starts.
            say("watching-session: every dispatch this session started, as it starts",
                at: start)
        }

        let deadline = bound.map { start.addingTimeInterval($0) }
        var everWatched = !watches.isEmpty
        var lastSweep = start

        while true {
            let now = Date()

            // NEW WORK JOINS THE STREAM. Only under a session watch: a caller
            // that named its dispatches named all of them, and a monitor that
            // added one they did not ask for would be answering a different
            // question. Swept once a second rather than every poll, because the
            // sweep lists a directory and the poll runs ten times a second —
            // EXCEPT while this watch holds nothing, when it sweeps every poll.
            // A session watch started before its first dispatch is a command
            // whose whole job is to be running when the first worker starts, and
            // a second's delay there is a second of the thing it exists for.
            if let session, now.timeIntervalSince(lastSweep) >= 1 || watches.isEmpty {
                lastSweep = now
                for id in ((try? store.identifiers()) ?? []).sorted(by: { $0.value < $1.value }) {
                    guard !seen.contains(id.value),
                          let record = try? store.record(id),
                          record.lineage?.root == session else { continue }
                    // A dispatch that had already ended before this monitor
                    // started is HISTORY, not an event. Announcing it would tell
                    // an agent its session had just finished work it finished an
                    // hour ago.
                    guard !record.state.isTerminal else {
                        seen.insert(id.value)
                        continue
                    }
                    if open(id, at: now) != nil { everWatched = true }
                }
            }

            for watch in watches where !watch.finished {
                guard let record = try? store.record(watch.id) else {
                    say("record unavailable: \(HostileScalars.escaping(watch.id.value))",
                        about: watch.id, at: now)
                    return 66
                }
                let id = watch.id

                if record.state != watch.observedState, record.state != .queued,
                   record.state != .launching {
                    say("state: \(record.state.rawValue)", about: id,
                        fact: record.state.isTerminal ? nil : .state,
                        json: ["state": record.state.rawValue], at: now)
                    watch.observedState = record.state
                    // Said while the work is STILL RUNNING — `awaiting_input` is
                    // not terminal, so an unbounded monitor sits through it and a
                    // caller reading a stream that has gone still needs telling
                    // the work is waiting on them.
                    //
                    // A REQUIREMENT and never a call, exactly as `Status` renders
                    // it: `reply` refuses without a message only the caller can
                    // compose, and without a turn for which there is no absent,
                    // zero, wildcard or latest form.
                    if record.state == .awaitingInput, let conversation = record.session {
                        say("awaiting-input: this dispatch is waiting on a reply you compose",
                            about: id, at: now)
                        say("awaiting-reply-to-turn: \(conversation.currentTurn)", about: id,
                            json: ["turn": conversation.currentTurn], at: now)
                    }
                }

                // WHAT THE WORKER ITSELF SAID, read through the SEALED journal
                // and nothing else.
                //
                // This process has no registry and never will — it is a shell
                // command reading a store — so the seal is taken from the record
                // it is already holding, exactly as `Status` takes it. A line in
                // `messages.jsonl` stamped with anybody else's token is another
                // dispatch's, and the journal drops it before this loop can see
                // it. Read BEFORE the ending is acted on, so the last thing a
                // worker said still reaches the stream when it said it on the way
                // out.
                let journal = WorkerJournal.of(id, under: root,
                                               sealedWith: record.declarationToken)
                let said = journal.messages()
                if said.count > watch.saidSoFar {
                    for message in said[watch.saidSoFar...] {
                        // ESCAPED through the one profile `Status` uses, which is
                        // what makes a message unable to forge a line: a newline
                        // inside it becomes `\u{A}` and stays in this value, so
                        // `state: succeeded` written by a worker arrives as text
                        // on a `worker-message` line and never as a line of
                        // cowork's own.
                        let text = HostileScalars.escaping(message.text)
                        say("worker-message: \(message.level.rawValue): \(text)", about: id,
                            json: ["level": message.level.rawValue, "text": text], at: now)
                    }
                    watch.saidSoFar = said.count
                }

                // AND WHAT IT IS WAITING TO BE TOLD. Only while it is still
                // there to be answered: the journal outlives the run, so a
                // question is still in it after the worker has gone, and telling
                // a caller to answer a dispatch that ended would send them to a
                // refusal.
                if !record.state.isTerminal, let asked = journal.pending,
                   watch.announcedQuestion != asked.number {
                    watch.announcedQuestion = asked.number
                    let text = HostileScalars.escaping(asked.text)
                    say("worker-question: \(text)", about: id,
                        json: ["text": text, "question": asked.number], at: now)
                    say("worker-question-id: \(asked.number)", about: id,
                        json: ["question": asked.number], at: now)
                    let call = Self.answering(id, question: asked.number)
                    say("worker-question-answer-with: \(call)", about: id,
                        json: ["tool": CoworkTool.reply.name,
                               "id": HostileScalars.escaping(id.value),
                               "answers_question": asked.number,
                               "call": call], at: now)
                    // A QUESTION ENDS A BOUNDED WATCH THE WAY AN ENDING DOES.
                    //
                    // The whole point of `--for` is a caller who cannot sit in a
                    // blocking read: they background this command and come back
                    // when it exits. A worker stopped on a question is a worker
                    // that will not move again until this caller moves, so a
                    // monitor that kept watching would burn the rest of its
                    // clock watching a thing that cannot change, and the agent
                    // would learn about the question a minute late or never.
                    //
                    // Bounded only. An unbounded watch was asked to see the work
                    // through and a question is not the end of it.
                    if bound != nil { return Self.askedOfYou }
                }

                // THE JUDGEMENT, taken outside this loop. Everything below acts
                // on it; nothing below re-derives it.
                let decision = MonitorReading.of(state: record.state,
                                                 settlement: record.settlement,
                                                 verdict: record.verdict?.state)

                if record.state.isTerminal {
                    if !watch.terminalSeen {
                        watch.terminalSeen = true
                        if let verdict = record.verdict {
                            say("verdict: \(verdict.state.rawValue) (\(verdict.strength.rawValue))",
                                about: id,
                                json: ["verdict": verdict.state.rawValue,
                                       "strength": verdict.strength.rawValue], at: now)
                        }
                    }
                    if case let .finish(status) = decision {
                        say("containment: \(record.containment.rawValue)", about: id,
                            json: ["containment": record.containment.rawValue], at: now)
                        say("settlement: \(record.settlement.rawValue)", about: id,
                            json: ["settlement": record.settlement.rawValue], at: now)
                        // REPORTED, never gated on: `Registry.seal` returns early
                        // leaving capture `active` when there was nothing to
                        // seal, and a monitor waiting for a seal that is not
                        // coming would wait on a dispatch that ended perfectly
                        // well.
                        say("capture: \(Self.stated(record.capture))", about: id,
                            json: ["capture": Self.stated(record.capture)], at: now)
                        // The MCP TOOL CALL, in the grammar `Status` mints,
                        // because `cowork output` is not a command this build
                        // has: `monitor` is the only argv subcommand there is and
                        // every other verb is a tool over stdio.
                        let call = DispatchStatus.call(
                            CoworkTool.output.name, ["id": id.value, "source": "stdout"])
                        say("next: \(call)", about: id,
                            json: ["tool": CoworkTool.output.name,
                                   "id": HostileScalars.escaping(id.value),
                                   "source": "stdout"],
                            at: now)
                        watch.finished = true
                        // ONE WORKER'S ENDING ENDS A SINGLE WATCH AND A BOUNDED
                        // ONE. A caller watching four workers to the end is
                        // watching four; a caller who supplied a clock cannot
                        // sit in the read, and the first ending is the news they
                        // were backgrounded for.
                        if !naming || bound != nil { return status }
                        continue
                    }
                }

                // THE MIRROR VOCABULARY, and the whole of it goes silent the
                // instant a terminal state is seen. `Registry.settleEvidence`
                // defers `removeLiveArtifacts`, which deletes `live/` and
                // `.monitors/` outright — so from settlement there is no account
                // to read, and a monitor holding on to report settlement would
                // otherwise raise an alarm about cowork's plumbing at the exact
                // moment everything went right.
                //
                // Nothing is said before the state has been, either: what the
                // mirror holds is not a header fact.
                guard decision == .watch(statingMirrorFacts: true),
                      watch.observedState != nil else { continue }
                let live = root.appendingPathComponent(id.value).appendingPathComponent("live")
                let reading = read(under: live)
                if let beat = reading.heartbeat {
                    if beat != watch.lastHeartbeat {
                        watch.lastHeartbeat = beat
                        watch.heartbeatMovedAt = now
                    }
                } else {
                    // No beat to read is not a frozen one. An absent account is
                    // the normal state of a mirror that has not started, and an
                    // account without the field was written by a build that had
                    // no beat to publish.
                    watch.heartbeatMovedAt = now
                }
                if reading.present, reading.bytes == 0 { watch.sawEmptyMirror = true }
                for (name, account) in [("stdout", reading.stdout), ("stderr", reading.stderr)] {
                    guard let account else { continue }
                    if watch.quietSince[name]?.bytes != account.bytesRead {
                        watch.quietSince[name] = (account.bytesRead, now)
                    }
                }
                let stalled = reading.present
                    && now.timeIntervalSince(watch.heartbeatMovedAt) >= MirrorLiveness.stallAfter

                // OFF THE CADENCE. A first arrival after a long silence is the
                // single most informative event in a watch, and holding it to the
                // next minute boundary throws away the one thing the caller was
                // waiting for.
                //
                // Announced only for a silence this monitor WATCHED — hence the
                // empty account it must have read first. Bytes already in the
                // mirror when it opened arrived where it was not looking, and
                // announcing them would date a silence nobody measured.
                if !watch.announcedArrival, !stalled, watch.sawEmptyMirror, reading.bytes > 0 {
                    watch.announcedArrival = true
                    let channel = (reading.stdout?.bytesRead ?? 0) > 0 ? "stdout" : "stderr"
                    let bytes = channel == "stdout"
                        ? (reading.stdout?.bytesRead ?? 0)
                        : (reading.stderr?.bytesRead ?? 0)
                    say("first-output: \(channel) \(bytes) B after "
                        + "\(Int(now.timeIntervalSince(start)))s of silence",
                        about: id, fact: .output,
                        json: ["channel": channel, "bytes": bytes,
                               "after_silence_s": Int(now.timeIntervalSince(start))], at: now)
                }

                if now >= watch.nextProgress {
                    watch.nextProgress = now.addingTimeInterval(every)
                    if stalled {
                        // A FROZEN BEAT WINS, and nothing whatever is said about
                        // the worker for this tick. The account is the only
                        // evidence there is, and a mirror that has stopped
                        // publishing is reporting nothing about anybody — a
                        // build that guessed `quiet` here would be calling a
                        // wedged flusher a silent worker.
                        say("mirror-stale: the mirror account did not advance; "
                            + "nothing is known about the worker",
                            about: id, fact: .mirror,
                            json: ["stalled_for_s":
                                    Int(now.timeIntervalSince(watch.heartbeatMovedAt))],
                            at: now)
                    } else if reading.bytes == 0 {
                        // NORMAL, and said out loud. Silence about the ordinary
                        // case reads as an omission a reader has to interpret,
                        // and interpreting it is what produced a nine-minute
                        // alarm over a healthy dispatch.
                        say("no output yet: nothing written on either channel",
                            about: id, fact: .output, json: ["stdout": 0, "stderr": 0], at: now)
                    } else {
                        var text = "output: stdout \(reading.stdout?.bytesRead ?? 0) B"
                            + " stderr \(reading.stderr?.bytesRead ?? 0) B"
                        // `quiet` is a claim about a worker that STOPPED
                        // talking, so it is made only for a channel that started
                        // — and dated from when this monitor first saw the count
                        // it is still seeing, never from a write it did not
                        // watch.
                        for name in ["stdout", "stderr"] {
                            guard let seen = watch.quietSince[name], seen.bytes > 0 else { continue }
                            let quiet = Int(now.timeIntervalSince(seen.since))
                            if quiet >= 1 { text += "; \(name) quiet \(quiet)s" }
                        }
                        say(text, about: id, fact: .output,
                            json: ["stdout": reading.stdout?.bytesRead ?? 0,
                                   "stderr": reading.stderr?.bytesRead ?? 0,
                                   "stdout_quiet_s": quietSeconds("stdout", at: now,
                                                                  in: watch.quietSince),
                                   "stderr_quiet_s": quietSeconds("stderr", at: now,
                                                                  in: watch.quietSince)],
                            at: now)
                    }
                }
            }

            let running = watches.filter { !$0.finished }
            // EVERY NAMED WORKER SEEN THROUGH. An unbounded watch over several
            // was asked to watch all of them, so it leaves when the last one has
            // ended — and a session watch leaves when the session has nothing
            // left running, which is the only stopping condition a set that can
            // grow has.
            if everWatched, running.isEmpty {
                say("all-ended: every dispatch this monitor watched has ended",
                    json: ["watched": watches.count], at: now)
                return watches.allSatisfy { watch in
                    (try? store.record(watch.id))?.verdict?.state == .succeeded
                } ? 0 : 1
            }

            // AN EXPIRY IS NOT AN ENDING, and this is the one place this command
            // could do a caller real harm: it used to return zero in silence,
            // which is byte-identical to the answer for work that succeeded, and
            // zero is what a caller branches on.
            //
            // Only while the work is still going. Once a terminal state is in
            // hand the ending is milliseconds away and abandoning it there would
            // throw away the answer the whole watch was for.
            if let deadline, now >= deadline, !running.contains(where: { $0.terminalSeen }) {
                say("bound-expired: the clock ran out, not the work — this dispatch was "
                    + "still running and no ending was established",
                    json: ["bound_s": bound ?? 0,
                           "running": running.count], at: now)
                return 75
            }
            for watch in running {
                guard let record = try? store.record(watch.id), ownerIsGone(for: record) else {
                    continue
                }
                say("unreconciled: the dispatch owner is gone; no worker outcome is established",
                    about: watch.id, json: ["state": record.state.rawValue], at: now)
                return 70
            }
            usleep(100_000)
        }
    }

    /// How long a channel has been quiet, for the object encoding. Zero rather
    /// than absent for a channel that never started: a key missing from one
    /// object and present in the next is a schema a consumer has to branch on,
    /// and the prose already says nothing about a channel with no bytes.
    private func quietSeconds(_ name: String, at now: Date,
                              in quietSince: [String: (bytes: UInt64, since: Date)]) -> Int {
        guard let seen = quietSince[name], seen.bytes > 0 else { return 0 }
        return max(0, Int(now.timeIntervalSince(seen.since)))
    }

    /// The bound as an argv spelling, DERIVED from the parsed value rather than
    /// echoed from the argument. `none` is stated rather than left out, because
    /// an absent line is not a statement and a reader needs to know before
    /// anything else whether this stream will see the ending at all.
    private var boundStated: String {
        guard let bound else { return "none" }
        guard bound.isFinite, bound == bound.rounded(), abs(bound) < 1e15 else { return "\(bound)s" }
        return "\(Int(bound))s"
    }

    /// Where the capture is in its one life, as information. The two reasons are
    /// cowork's own constants and are escaped anyway, on the rule that keeps
    /// safety a property of the renderer rather than of what happens to reach it.
    private static func stated(_ capture: CaptureState?) -> String {
        switch capture {
        case .none: "unrecorded"
        case .active: "active"
        case .sealed: "sealed"
        case let .disabled(reason): "disabled (\(HostileScalars.escaping(reason)))"
        case let .unavailable(reason): "unavailable (\(HostileScalars.escaping(reason)))"
        }
    }

    private func read(under live: URL) -> Reading {
        Reading(stdout: account(at: live.appendingPathComponent("stdout.account")),
                stderr: account(at: live.appendingPathComponent("stderr.account")))
    }

    private func account(at file: URL) -> Account? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        var bytesRead: UInt64?
        var heartbeat: UInt64?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("bytes-read:") {
                bytesRead = UInt64(line.dropFirst("bytes-read:".count)
                    .trimmingCharacters(in: .whitespaces))
            } else if line.hasPrefix("mirror-heartbeat:") {
                heartbeat = UInt64(line.dropFirst("mirror-heartbeat:".count)
                    .trimmingCharacters(in: .whitespaces))
            }
        }
        guard let bytesRead else { return nil }
        return Account(bytesRead: bytesRead, heartbeat: heartbeat)
    }

    private func ownerIsGone(for record: DispatchRecord) -> Bool {
        guard let owner = record.owner else { return false }
        let lease = EpochLease.file(root: root, epoch: owner)
        return (try? RecordLock(leasing: lease).withExclusionIfFree { true }) ?? false
    }

    private func line(_ text: String) {
        FileHandle.standardOutput.write(Data((text + "\n").utf8))
    }
}
