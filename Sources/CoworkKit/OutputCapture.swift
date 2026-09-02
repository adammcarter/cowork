import Foundation

/// How one channel's capture ended.
///
/// The distinction sealing exists to make. A tail of bytes says nothing about
/// what follows it, and the four answers here are what a caller acts on
/// differently: only the first makes the retained bytes a COMPLETE suffix of
/// what the worker said.
public enum CaptureEnding: Equatable, Sendable {
    /// The channel ended. Nothing follows the retained bytes.
    case eof
    /// `read(2)` failed non-retryably, so an unknown suffix was lost.
    case readFault(errno: Int32)
    /// Cowork stopped listening — most plainly because a descendant kept the
    /// write end open and no end-of-file was ever going to arrive. The bytes
    /// are good; what nobody observed is what came after them.
    case forcedCutoff
    /// The process holding the ring died before it could seal. No byte account
    /// survives it.
    case ownerLost

    /// The word a page carries.
    public var name: String {
        switch self {
        case .eof: "eof"
        case .readFault: "read_fault"
        case .forcedCutoff: "forced_cutoff"
        case .ownerLost: "owner_lost"
        }
    }

    /// Whether the retained bytes are the END of what the channel carried.
    ///
    /// True after a clean end-of-file and after nothing else. A forced cutoff
    /// and a read fault each carry an unknown suffix BY CONSTRUCTION, and
    /// saying otherwise would claim the worker had finished speaking when
    /// cowork had merely stopped listening.
    public var suffixIsComplete: Bool { self == .eof }

    static func named(_ word: String, errno: Int32?) -> CaptureEnding? {
        switch word {
        case "eof": .eof
        case "read_fault": .readFault(errno: errno ?? 0)
        case "forced_cutoff": .forcedCutoff
        case "owner_lost": .ownerLost
        default: nil
        }
    }
}

/// One channel's retained tail and the account of what it cost.
///
/// A value, taken once the ring is frozen. Everything a sealed generation
/// records about a source comes from here, so a sealer never reaches into live
/// state and a page never asks a running dispatch a question.
public struct CapturedSource: Equatable, Sendable {
    /// The retained bytes, in the order the worker wrote them. RAW: a byte that
    /// is not valid UTF-8 is here exactly as it arrived, because a store that
    /// decoded into a `String` would replace it and there would be no way back.
    public let bytes: Data
    /// Every byte cowork accepted off this descriptor.
    public let bytesRead: UInt64
    /// What the ring dropped to stay bounded. Exact at a successful seal — the
    /// ring counted both ends of it — and never a zero standing in for a number
    /// nobody took.
    ///
    /// Counted in the bytes the RING HELD, which after ADR 006 clause 7 are the
    /// redacted ones: retained plus evicted is everything the ring produced.
    /// `bytesRead` stays the raw count off the descriptor, so the two agree
    /// exactly when nothing was replaced — which is the point. Subtracting a
    /// redacted retained length from a raw read count would manufacture an
    /// eviction that never happened, in the one field a reader uses to decide
    /// whether the tail they hold is the whole answer (ADR 020).
    public let bytesEvicted: UInt64
    /// How many occurrences of a credential COWORK ITSELF RESOLVED were
    /// replaced in this channel (ADR 006 clause 7's second half: it records
    /// THAT redaction occurred). A count and never a sample — nothing about the
    /// value's bytes, its head or its length travels beside it.
    ///
    /// Zero is a statement rather than a silence: cowork held a pattern and
    /// this channel never carried it.
    public let redactions: Int
    public let ending: CaptureEnding
    /// The continuation handle this channel carried, read off the bytes as they
    /// went past rather than out of what survived the bound.
    ///
    /// `nil` for every channel nobody was reading one from — stderr, and every
    /// row that declares no continuation mechanism — and for one that was read
    /// and said nothing. Both are the same honest answer here: this capture has
    /// no handle to offer, and the record says so rather than guessing.
    ///
    /// It is on the CAPTURE and not on the transcript because it is a fact
    /// about the whole stream, and the transcript is a fact about its tail.
    public let continuationHandle: String?

    public var bytesRetained: UInt64 { UInt64(bytes.count) }

    /// Spelled out rather than memberwise so `redactions` can default. A caller
    /// from before redaction existed then says "nothing was replaced" by
    /// construction instead of by omission.
    init(bytes: Data, bytesRead: UInt64, bytesEvicted: UInt64,
         redactions: Int = 0, ending: CaptureEnding,
         continuationHandle: String? = nil) {
        self.bytes = bytes
        self.bytesRead = bytesRead
        self.bytesEvicted = bytesEvicted
        self.redactions = redactions
        self.ending = ending
        self.continuationHandle = continuationHandle
    }

    /// This channel as a DERIVED text view: the last two thousand bytes, and
    /// what it took to get there.
    ///
    /// The tail because workers echo their own prompt, and the failure is at
    /// the END essentially by definition (ADR 020). The loss it reports is BOTH
    /// losses — what the ring evicted to stay bounded and what the text budget
    /// dropped on top — because a caller reading `status` is owed the distance
    /// from what the worker said, not the distance from what cowork happened to
    /// still be holding.
    ///
    /// Here rather than beside its first caller, because a second worker kind
    /// now needs the same rule and this repo has already paid once for a
    /// retention rule that lived at three call sites.
    ///
    /// The replacement happened on the way INTO the ring, so by here there is
    /// no value left to cut in half: a redactor placed after this budget could
    /// only ever see what survived it, and a value lying across the boundary
    /// would have its head dropped with the rest and its tail left sitting at
    /// the front of the retained text with nothing to match it by.
    var summarised: Transcript {
        let kept = Transcript.keeping(bytes)
        guard bytesEvicted > 0 else {
            return Transcript(text: kept.text, droppedBytes: kept.droppedBytes,
                              isValidText: kept.isValidText, redactions: redactions)
        }
        // Clamped rather than converted. A count past `Int.max` is a worker
        // that emitted nine exabytes and is not going to happen — but an
        // unchecked conversion TRAPS, and a supervisor that crashes rendering a
        // summary would take every other dispatch it was holding with it.
        return Transcript(text: kept.text,
                          droppedBytes: kept.droppedBytes + Int(clamping: bytesEvicted),
                          isValidText: kept.isValidText, redactions: redactions)
    }
}

/// Both of a worker's channels, frozen.
public struct CapturedOutput: Equatable, Sendable {
    public let standardOutput: CapturedSource
    public let standardError: CapturedSource
}

/// A preallocated circular byte buffer, appended to on the reader's own thread.
///
/// **Three properties, and each of them is a finding.**
///
/// ```
///   RAW BYTES        a `Transcript` holds a String, so invalid UTF-8 is
///                    replaced on the way in and the original is gone
///                    irreversibly (finding 3)
///
///   NO ENQUEUE       every append happens synchronously, here, on the queue
///                    the read handler already runs on. A queue that returns
///                    immediately still retains every pending `Data`, so
///                    memory would grow without bound IN FRONT of the bound
///                    (finding 4)
///
///   O(chunk)         work proportional to what arrived and never to what is
///                    held. A shifting or reallocating representation copies
///                    the retained tail on every append, which is quadratic
///                    cost inside the drain callback — and cost inside the
///                    callback fills the kernel pipe and changes the worker
///                    (finding 14)
/// ```
///
/// A lock rather than actor isolation, and a lock whose owner does no slow
/// work: the only thing under it is a `memcpy` and four integers. Actor
/// isolation would mean a hop per read, which reorders two runs of bytes the
/// source produced in order — and a transcript assembled that way is not the
/// one the worker wrote.
final class CaptureRing: @unchecked Sendable {
    private let lock = NSLock()
    /// Allocated once, at the size admitted before the worker started, and
    /// never grown. Its size IS the bound.
    private var storage: [UInt8]
    private let capacity: Int
    /// Where the oldest retained byte sits.
    private var start = 0
    /// How many bytes are retained right now.
    private var held = 0
    /// Every byte ever accepted, RAW, as it came off the descriptor. `UInt64`,
    /// because a long-lived session can out-count an `Int32` and a counter that
    /// wrapped would report a loss smaller than the truth.
    ///
    /// It is the worker's own number and redaction does not touch it. A count
    /// taken after replacement would be a statement about cowork's editing
    /// wearing the worker's name.
    private var accepted: UInt64 = 0
    /// Every byte this ring ever PRODUCED — what `accepted` became after
    /// replacement, and the space every position in this ring is measured in.
    ///
    /// **Two counters and not one, deliberately.** The ring stores redacted
    /// bytes, so `start`, `held` and a mirror's cursor are all coordinates in
    /// redacted space; `bytes-read` and only `bytes-read` is raw. Letting one
    /// number play both parts is how a mirror gaps or repeats itself, and how a
    /// dispatch that lost nothing comes to report a loss.
    ///
    /// Equal to `accepted` byte for byte whenever nothing was replaced, which
    /// is every dispatch that declared no credential.
    private var emitted: UInt64 = 0
    /// True once a count overflowed and the exact account was lost. Nothing
    /// sets it today — `UInt64` does not overflow at any rate a pipe can
    /// sustain — and it exists so that if one ever does, the answer degrades to
    /// unknown rather than to a wrong number.
    private var counted = true
    private var ending: CaptureEnding?
    private var frozen = false
    /// The replacement, or `nil` when this dispatch resolved no credential.
    ///
    /// **On the way IN, and this is the finding that placed it here.** The
    /// obvious site is the freeze, where one edit would close the transcript,
    /// the record, the sealed bytes and both `output` views at once. But the
    /// ring is a BOUNDED WINDOW whose oldest bytes are overwritten while the
    /// worker is still running, and the window's first byte can land in the
    /// middle of a credential — by the time the freeze looks there is no
    /// occurrence left to match, only its tail sitting at the front of the
    /// sealed bytes. Measured at `live_bytes_per_source = 4096`: the sealed
    /// generation began with the last thirteen bytes of the resolved value.
    ///
    /// Here it is also the one mechanism serving BOTH doors out of this ring —
    /// `freezeAndSnapshot` and `read(since:)` — so the live mirror is covered
    /// by the same code rather than by a second copy of the rule.
    private var redactor: CredentialRedactor?
    /// How many occurrences this ring replaced. Read off the redactor at the
    /// freeze, which is the only moment the answer is final.
    private var redactions = 0
    /// The continuation field this channel is being read for, or `nil` when
    /// nobody is reading one — stderr, an endpoint's rings, and every row that
    /// declares no continuation mechanism. Absent, it costs nothing at all.
    ///
    /// **In FRONT of the window, which is the entire point.** A handle is
    /// printed once, usually on the first line, and the ring is a bounded tail:
    /// by the freeze there is nothing left to read it out of. The same argument
    /// that put the redactor on the way IN puts this here — except that the
    /// redactor is protecting the bytes and this is outliving them.
    private var scanner: ContinuationScanner?
    /// What the scanner settled at the freeze. Read once, there, because that
    /// is the only moment the answer is final.
    private var handle: String?

    init(capacity: Int, scanningFor field: String? = nil,
         redacting: CredentialRedaction = .none) {
        self.capacity = max(0, capacity)
        storage = [UInt8](repeating: 0, count: max(0, capacity))
        redactor = CredentialRedactor(redacting)
        // An empty field is a row declaring no mechanism, and it is a value
        // like any other: nothing is read and nothing is claimed.
        scanner = (field?.isEmpty == false) ? field.map(ContinuationScanner.init) : nil
    }

    /// Bytes off the pipe, in the order the pipe produced them.
    ///
    /// Ignored once frozen: a delivery arriving after the generation has been
    /// snapshotted would change an answer somebody is already acting on.
    func append(_ bytes: Data) {
        guard !bytes.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        guard !frozen else { return }
        // The RAW count, before anything is replaced and whatever is held back.
        accepted &+= UInt64(bytes.count)
        guard let redactor else { return retain(bytes) }
        // Cheap by construction: one array lookup per byte where nothing
        // matches, and no allocation beyond the produced chunk. Slow work here
        // holds the lock the descriptor's read handler needs, which fills the
        // kernel pipe and changes the worker being observed.
        retain(redactor.consume(bytes))
    }

    /// Put produced bytes into the bounded window. Called with the lock held,
    /// and with bytes that have already been through the redactor — nothing
    /// unredacted is ever written into this storage.
    private func retain(_ bytes: Data) {
        emitted &+= UInt64(bytes.count)
        // BEFORE the capacity guard, so a dispatch running with capture
        // explicitly off — a ring of no bytes, which accepts everything and
        // keeps nothing — still leaves a conversation somebody can continue.
        // A machine short of memory is not one that should lose its handles.
        scanner?.consume(bytes)
        guard capacity > 0, !bytes.isEmpty else { return }

        // A single callback larger than the whole ring keeps its SUFFIX
        // directly rather than being copied round the buffer capacity times.
        // The work stays proportional to the ring, not to the chunk.
        if bytes.count >= capacity {
            bytes.suffix(capacity).withUnsafeBytes { source in
                storage.withUnsafeMutableBytes { destination in
                    destination.copyMemory(from: source)
                }
            }
            start = 0
            held = capacity
            return
        }

        let arriving = bytes.count
        // Where the next byte goes: one past the newest retained one, wrapped.
        var write = (start + held) % capacity
        bytes.withUnsafeBytes { source in
            storage.withUnsafeMutableBytes { destination in
                // At most two copies — the run up to the end of the buffer and
                // whatever wraps to the front.
                let toEnd = min(arriving, capacity - write)
                destination.baseAddress!.advanced(by: write)
                    .copyMemory(from: source.baseAddress!, byteCount: toEnd)
                if toEnd < arriving {
                    destination.baseAddress!
                        .copyMemory(from: source.baseAddress!.advanced(by: toEnd),
                                    byteCount: arriving - toEnd)
                }
            }
        }
        write = (write + arriving) % capacity
        if held + arriving > capacity {
            // The oldest bytes have been written over. Tail-first retention is
            // the whole design: a worker that echoes its own prompt fills the
            // head with the caller's own words, and the failure is at the END
            // essentially by definition.
            start = write
            held = capacity
        } else {
            held += arriving
        }
    }

    /// How this channel's capture ended. The FIRST answer stands: a source
    /// delivers exactly one terminal event, and a cutoff arriving behind an
    /// end-of-file already read must not overwrite it.
    func finish(_ how: CaptureEnding) {
        lock.withLock {
            guard ending == nil else { return }
            ending = how
        }
    }

    /// Whether this channel was seen to end.
    var sawEOF: Bool {
        lock.withLock { ending == .eof }
    }

    /// A stable slice of the still-retained tail after an absolute cursor.
    ///
    /// A live mirror never consumes bytes: it has its own cursor and the
    /// terminal seal remains entitled to the whole tail. The copy is made
    /// while the ring is locked, so an append is seen whole or not yet seen;
    /// returning a view into the backing store would let a later append change
    /// an answer that has already been handed to the mirror.
    ///
    /// **The cursor is in PRODUCED bytes and `bytesRead` is in raw ones**, and
    /// they are handed back together because a mirror needs both and cannot
    /// derive either from the other. The cursor has to be in the space this
    /// ring stores or the arithmetic below gaps or repeats; the account a
    /// mirror publishes has to be the worker's own number or it would report a
    /// hold-back as bytes that never arrived.
    func read(since cursor: UInt64)
        -> (bytes: Data, gap: UInt64, cursor: UInt64, bytesRead: UInt64) {
        lock.withLock {
            // A frozen ring has become the sealer's immutable generation. It
            // cannot honestly advance a live reader after that boundary.
            guard !frozen else { return (Data(), 0, cursor, accepted) }

            let oldest = emitted - UInt64(held)
            let first = max(cursor, oldest)
            let gap = first - cursor
            let offset = Int(first - oldest)
            let count = held - offset
            var bytes = Data(capacity: count)

            if count > 0 {
                let readStart = (start + offset) % capacity
                let toEnd = min(count, capacity - readStart)
                bytes.append(contentsOf: storage[readStart..<(readStart + toEnd)])
                if toEnd < count {
                    bytes.append(contentsOf: storage[0..<(count - toEnd)])
                }
            }

            return (bytes, gap, emitted, accepted)
        }
    }

    /// Nothing more belongs to this channel, and this is everything it held.
    ///
    /// Freezing and snapshotting in one turn, under one lock, because they are
    /// one fact: a snapshot taken before the freeze could miss a delivery that
    /// then had nowhere to go, and one taken after could be handed a ring
    /// somebody was still appending to.
    ///
    /// The default ending is a forced cutoff and never an end-of-file. Nothing
    /// here observed the channel ending, and `eof` is the one word that would
    /// claim it had.
    func freezeAndSnapshot() -> CapturedSource {
        lock.withLock {
            // The held-back tail goes in FIRST. Nothing further can arrive to
            // complete a pattern, so what was being held for that possibility
            // is now decided and belongs in the transcript — a hold-back that
            // was never released would be a real loss rather than a delay.
            if let redactor {
                retain(redactor.flush())
                redactions = redactor.count
            }
            // AFTER the redactor's hold-back has been retained, so the last
            // line the scanner judges is the whole last line, and before the
            // freeze, so nothing can arrive behind the answer.
            handle = scanner?.finish()
            frozen = true
            let how = ending ?? .forcedCutoff
            ending = how
            var bytes = Data(capacity: held)
            if held > 0 {
                let toEnd = min(held, capacity - start)
                bytes.append(contentsOf: storage[start..<(start + toEnd)])
                if toEnd < held { bytes.append(contentsOf: storage[0..<(held - toEnd)]) }
            }
            // The ring's memory goes here rather than at deinit: the commitment
            // taken before the worker started is released on the same boundary,
            // and holding a megabyte of zeroes behind a snapshot of the same
            // bytes would make the bound mean half of what it says.
            storage = []
            start = 0
            let read = counted ? accepted : 0
            // Both ends of the eviction are the ring's OWN, in the ring's own
            // space: everything it produced, less what it is still holding.
            // Subtracting a retained count from the RAW read count is where the
            // marker's length would turn into a loss nobody suffered — and,
            // when a marker is longer than the value it replaced, into a
            // `UInt64` that underflowed to a colossal number.
            let produced = counted ? emitted : 0
            return CapturedSource(bytes: bytes, bytesRead: read,
                                  bytesEvicted: produced > UInt64(bytes.count)
                                      ? produced - UInt64(bytes.count) : 0,
                                  redactions: redactions, ending: how,
                                  continuationHandle: handle)
        }
    }
}

/// What every live capture on this machine may hold between them.
///
/// A per-source bound multiplied by an unbounded dispatch count is not a
/// process bound (finding 7): a thousand dispatches each holding two maximum
/// rings commits gigabytes before cowork's own overhead, and a supervisor
/// killed for memory erases every volatile ring it was holding and interferes
/// with every unrelated dispatch it was watching.
///
/// So the commitment is taken BEFORE the worker exists, and a dispatch that
/// cannot be given its rings is told so rather than silently given less.
public final class LiveCaptureMemory: @unchecked Sendable {
    private let lock = NSLock()
    private let total: Int
    private var committed = 0

    public init(total: Int) {
        self.total = max(0, total)
    }

    /// Commit `bytes` if the whole machine can still afford them.
    ///
    /// All or nothing. Handing back a smaller ring than was asked for is the
    /// one answer the design forbids: a caller would believe they have a
    /// transcript coming and get a shorter one, with nothing in the record to
    /// say which.
    func admit(_ bytes: Int) -> Bool {
        lock.withLock {
            // Checked arithmetic, because a budget read from a file and a count
            // that grows are exactly where an overflow would silently admit
            // everything.
            let (sum, overflowed) = committed.addingReportingOverflow(bytes)
            guard !overflowed, sum <= total else { return false }
            committed = sum
            return true
        }
    }

    /// Give the commitment back. Called on every path that took one, including
    /// the ones that never reached a spawn.
    func release(_ bytes: Int) {
        lock.withLock { committed = max(0, committed - bytes) }
    }
}
