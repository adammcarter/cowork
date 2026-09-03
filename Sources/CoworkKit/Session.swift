import Foundation

/// The whole conversational protocol as ONE REVIEWED UNIT, owned by code
/// (the 2026-08-05 live-session design, v3).
///
/// Configuration selects an identifier and authors nothing. That is ADR 007
/// clause 5's shape exactly, and the reason is the one that killed every
/// alternative: configuration that can define framing can define success, and
/// configuration that can define success can lie. So a driver owns initial-task
/// delivery, reply framing, the turn-result declaration and close semantics
/// together — no delimiter, no completion regex, no frame template, no success
/// string may arrive through a file.
///
/// The registry is CLOSED. A plausible-looking identifier is not a reviewed
/// one, and a name outside this list is refused by name rather than by a syntax
/// check a plausible name would pass.
public struct SessionDriver: Equatable, Sendable {
    /// The wire-protocol family this driver speaks. A protocol name and never a
    /// vendor's: a driver is selected by what a worker SPEAKS, and two vendors
    /// speaking one protocol select one driver.
    public let identifier: String
    /// Which reviewed revision of it. A mutable name alone cannot say which
    /// version was frozen into a live dispatch.
    public let version: String

    /// What proves exact protocol compatibility between the process that froze
    /// this driver and one that never had it.
    ///
    /// Derived from the driver's own protocol facts and from nothing else. It
    /// carries no task text and no configured value, because it exists to prove
    /// protocol equality and not to render anybody's configuration — a
    /// fingerprint that quoted a row would leak what somebody was asked to do
    /// into every `status` a session ever answers.
    ///
    /// Stored rather than recomputed on read, so a record rebuilt by a later
    /// build reports the fingerprint that was actually FROZEN. Recomputing
    /// would make a protocol change look retroactively like compatibility.
    public let fingerprint: String

    /// A driver this build reviewed, fingerprinted from its own protocol facts.
    ///
    /// The grammar is the driver's OWN and arrives with it. It was a type-wide
    /// constant while there was one driver, which made the fingerprint a
    /// function of identifier and version alone — and would have had a
    /// process-per-turn driver, which has no frames and no journal, carrying
    /// `frame=line-delimited-json;result=turn-path-sealed` as its protocol
    /// facts. A fingerprint that states another driver's wire format proves
    /// nothing about compatibility and misdescribes what ran.
    ///
    /// `coworkSessionV1` passes the same string it always had, so its
    /// fingerprint does not move and no live record is invalidated.
    public init(identifier: String, version: String, grammar: String) {
        self.identifier = identifier
        self.version = version
        self.fingerprint = Self.fingerprinting(identifier: identifier, version: version,
                                               grammar: grammar)
    }

    /// A driver read back off a record, carrying the fingerprint that was
    /// frozen into it — including one whose identifier this build has never
    /// reviewed, which is still a fact a reader may report and not one it may
    /// invent.
    public init(identifier: String, version: String, fingerprint: String) {
        self.identifier = identifier
        self.version = version
        self.fingerprint = fingerprint
    }

    private static func fingerprinting(identifier: String, version: String,
                                       grammar: String) -> String {
        "cw-session-driver-1-" + digest("\(identifier)\n\(version)\n\(grammar)\n")
    }

    /// `cowork-session-v1`, the driver the live-session slice ships.
    ///
    /// Line-delimited JSON frames on the worker's stdin, one whole frame per
    /// turn; the initial task is turn 1 and arrives as a frame like every later
    /// one; the turn result is appended to `COWORK_TURN_PATH` sealed with the
    /// dispatch's own `COWORK_DECLARE_TOKEN`; the pipe is closed only when the
    /// session ends, and that close is how the worker is told it is over.
    public static let coworkSessionV1 = SessionDriver(
        identifier: "cowork-session-v1", version: "1",
        grammar: "frame=line-delimited-json;turn1=framed;result=turn-path-sealed;close=eof")

    /// `resume-per-turn`: the conversation as ONE PROCESS PER TURN, on the keys
    /// a resumable row already declares.
    ///
    /// It exists because the driver beside it was unreachable. `cowork-session-v1`
    /// needs a worker that reads framed JSON on a held stdin and appends sealed
    /// results to a journal, and no real CLI does that — so on every configured
    /// backend `reply` and `finish` had nothing to talk to. Every row that can
    /// be RESUMED already declares the whole mechanism: `resume_args`,
    /// `continuation_field`, `task_delivery`, `args`, and a `verdict` rule.
    ///
    /// So this driver authors nothing and adds no configuration key. It runs
    /// turn 1 as the row's ordinary launch, judges it by the row's own frozen
    /// verdict rule, reads the handle out of that turn's own stdout through
    /// `continuation_field`, and launches turn N+1 with `resume_args`
    /// substituted and the caller's message delivered by `task_delivery`.
    /// Cowork learns nothing about any product to do it: what it knows is the
    /// mechanism, exactly as `resume` already knows it.
    ///
    /// **Nothing is alive between turns**, which is the one way it differs from
    /// v1 in kind rather than in wire format. `finish` therefore has no process
    /// to close and IS the ending; a turn that issues no handle ends the session
    /// by name rather than leaving a reply to start a fresh worker.
    public static let resumePerTurn = SessionDriver(
        identifier: "resume-per-turn", version: "1",
        grammar: "turn=one-process;turn1=row-launch;reply=resume-args-and-task-delivery;"
            + "result=row-verdict-rule;handle=continuation-field;close=no-process")

    /// Whether a turn under this driver is the ROW'S OWN LAUNCH — argv,
    /// `model_args`, `effort_args` and all — or a launch through the driver's
    /// own pipe that never runs the row's arrays.
    ///
    /// The distinction decides whether a model-aware row may hold a
    /// conversation. Under `cowork-session-v1` a model named at dispatch has
    /// nowhere to go, so configuration refuses the pair at load rather than
    /// dropping the model silently. Under `resume-per-turn` every turn is a
    /// one-shot launch of the row, so the model lands exactly where a plain
    /// dispatch puts it, and refusing the pair would forbid a conversation on
    /// every row that takes a model — which, once every row did, was every row.
    public var launchesTheRow: Bool { identifier == Self.resumePerTurn.identifier }

    /// Every driver this build has reviewed. A list rather than a predicate, so
    /// a refusal can enumerate what was on offer.
    public static let reviewed: [SessionDriver] = [coworkSessionV1, resumePerTurn]

    /// The reviewed driver with this identifier, or `nil` — which is a refusal
    /// and never a reason to invent one.
    public static func named(_ identifier: String) -> SessionDriver? {
        reviewed.first { $0.identifier == identifier }
    }

    /// What a record that stored no fingerprint, for a driver this build has
    /// never reviewed, reports as one.
    ///
    /// A word rather than a digest, because a digest here would be a
    /// measurement nobody made: the fingerprint is over a driver's own protocol
    /// facts and this build holds none for that identifier.
    public static let fingerprintNotRecorded = "cw-session-driver-1-not-recorded"

    /// FNV-1a, 64 bits, as sixteen hexadecimal digits — the same reason
    /// `Capabilities` writes its own out. `Hasher` is seeded per process, and
    /// two servers that disagreed about a fingerprint would refuse each other's
    /// sessions for no reason at all.
    private static func digest(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(format: "%016lx", hash)
    }
}

/// The three measured bounds a session runs under (the live-session design, v2).
///
/// Three, because there are three risks, and one timer paused and resumed
/// cannot express all three: a worker doing work, a human being slow, and a
/// conversation that must not be kept alive indefinitely by continuing to
/// answer it. Numbers are the only thing a session row may carry beyond the
/// driver identifier — a bounded number is inert data where a delimiter is
/// grammar.
///
/// **Each of the three is opt-in on its own**, and absent means absent. A
/// conversation whose row declares nothing waits as long as its worker and its
/// human take, exactly as a one-shot with no `timeout_seconds` does: three
/// risks are three reasons a user might CHOOSE a limit, not three limits cowork
/// gets to impose. Declaring one leaves the other two unbounded, because a
/// number conjured beside a declared one would be a limit nobody wrote down.
public struct SessionBounds: Equatable, Sendable {
    /// Runs during delivery AND execution of one turn, where the row declares
    /// one. Its `phase` says which half expired, which is what settles that
    /// input delivery is part of this bound rather than a fourth deadline
    /// wearing the same name.
    public let turn: Duration?
    /// Runs in `awaiting_input`, where the row declares one. A human is slow,
    /// not a hang, and reporting this as the turn limit would say the worker
    /// overran when the worker had finished and was waiting.
    public let inputWait: Duration?
    /// Absolute, and runs throughout. The one a caller cannot extend — where
    /// the row asked for one at all.
    public let total: Duration?

    public init(turn: Duration? = nil,
                inputWait: Duration? = nil,
                total: Duration? = nil) {
        self.turn = turn
        self.inputWait = inputWait
        self.total = total
    }

    /// A conversation nothing declared a limit for. It ends when the worker
    /// ends it, when the caller finishes it, or when cowork is asked to stop.
    public static let unbounded = SessionBounds()
}

/// What a `[cli.<name>.session]` row amounts to: a selected identifier and the
/// bounds. It holds no grammar, by construction rather than by review.
public struct SessionSelection: Equatable, Sendable {
    public let driver: String
    public let bounds: SessionBounds

    public init(driver: String, bounds: SessionBounds = .unbounded) {
        self.driver = driver
        self.bounds = bounds
    }
}

// MARK: What a turn is

/// How far one reply's bytes got. A CLOSED vocabulary, and `uncertain` is a
/// real member: a crash after the pipe write and before durable settlement
/// leaves cowork unable to say whether the worker received anything, and it
/// says exactly that. Absent evidence is never filled in with success.
public enum InputTransfer: String, Codable, Equatable, Sendable, CaseIterable {
    /// Admitted into the writer. Cowork has promised to try, and nothing more.
    case pending
    /// The reviewed frame reached the pipe whole. Still not a claim that the
    /// worker read or parsed it — that would be a receipt nothing established.
    case complete
    /// EPIPE, a partial write, a lost channel. The station claims, then contains.
    case fault
    /// The process that would have settled this is gone. Neither `complete`
    /// (which vouches for a delivery nobody observed) nor `fault` (which throws
    /// away one that may well have happened) is true.
    case uncertain
}

/// Which of the three bounds was measured and exceeded.
///
/// Required on every `timed_out` record, structurally: `timed_out` has never
/// meant "the worker computed too long", and a session that sat waiting for a
/// person for an hour would otherwise read exactly like a worker that wedged.
public enum TimeoutLimit: String, Codable, Equatable, Sendable, CaseIterable {
    case turn
    case inputWait = "input_wait"
    case total
}

/// Which half of the per-turn bound ran out. Belongs to `turn` and to nothing
/// else — that is what settles input delivery as a PHASE of one bound rather
/// than a fourth deadline wearing the same name.
public enum TimeoutPhase: String, Codable, Equatable, Sendable, CaseIterable {
    case inputDelivery = "input_delivery"
    case workerExecution = "worker_execution"
}

/// Whose ending a cancellation was.
///
/// Required on every `cancelled` record. `cancelled` has never meant only
/// "somebody asked for it" — owner loss and shutdown reach it too — and the
/// closed cause is what stops the word reading that way.
public enum CancellationCause: String, Codable, Equatable, Sendable, CaseIterable {
    case callerRequested = "caller_requested"
    case ownerLoss = "owner_loss"
    case shutdown
    /// EPIPE, a partial write, a lost channel. Nothing about the WORKER went
    /// wrong — it is alive and it did its turn — only the channel to it broke,
    /// and `failed` would say the work failed when the work never got the
    /// message.
    case inputDeliveryFault = "input_delivery_fault"
}

/// The cause a terminal state carries, where the state alone would be two facts
/// wearing one word (the live-session design, v6).
///
/// **A bare `timed_out` or a bare `cancelled` record is INVALID**, and it is
/// made unrepresentable here rather than merely unrendered: the word is not
/// doing the work alone, and an optional provenance field nobody is required to
/// read is the shape the round-5 finding rejected.
public enum TerminalCause: Equatable, Sendable {
    case timedOut(limit: TimeoutLimit, phase: TimeoutPhase?)
    case cancelled(CancellationCause)

    /// Why a decoded pair does not describe a record any writer could have
    /// produced. Its own type so the store's decoder can say which of the four
    /// contradictions it found rather than refusing everything with one word.
    public enum Invalid: Error, Equatable, Sendable {
        case stateNeedsACause(DispatchState)
        case stateCannotCarryACause(DispatchState)
        case boundOutsideVocabulary(String)
        case causeOutsideVocabulary(String)
        case phaseOutsideVocabulary(String)
        case perTurnBoundNeedsAPhase
        case boundHasNoPhases(TimeoutLimit)

        public var reason: String {
            switch self {
            case let .stateNeedsACause(state):
                "\(state.rawValue) carries no cause, and a bare one is two facts wearing one word"
            case let .stateCannotCarryACause(state):
                "\(state.rawValue) cannot carry a terminal cause, and one here is two "
                    + "claims that cannot both be true"
            case let .boundOutsideVocabulary(spelling):
                "`\(spelling)` is not a measured bound; the closed vocabulary is "
                    + TimeoutLimit.allCases.map(\.rawValue).joined(separator: ", ")
            case let .causeOutsideVocabulary(spelling):
                "`\(spelling)` is not a cancellation cause; the closed vocabulary is "
                    + CancellationCause.allCases.map(\.rawValue).joined(separator: ", ")
            case let .phaseOutsideVocabulary(spelling):
                "`\(spelling)` is not a turn phase; the closed vocabulary is "
                    + TimeoutPhase.allCases.map(\.rawValue).joined(separator: ", ")
            case .perTurnBoundNeedsAPhase:
                "a per-turn timeout says which half of the turn ran out"
            case let .boundHasNoPhases(limit):
                "\(limit.rawValue) has no phases; a phase belongs to the per-turn limit alone"
            }
        }
    }

    /// The schema version from which a cause is DEMANDED.
    ///
    /// The rule was right and it was applied to bytes that predate it. Every
    /// `cancelled` or `timed_out` dispatch already on a user's disk was written
    /// by a build that had no cause to write, so demanding one condemned real
    /// history as damage — and the stored version had not moved, so nothing
    /// could tell an old record from a broken new one.
    ///
    /// The rule stays total over everything any CURRENT writer produces, which
    /// is all it ever needed to be.
    public static let versionThatDemandsACause = 4

    /// The cause these stored spellings describe, or why they describe none.
    ///
    /// Every route into a record converges on this — recovery, a second
    /// process, a later build reading bytes nobody rendered — which is why the
    /// rule lives at the decoder and not at a renderer two paths happen to
    /// share. The WRITER runs it too, over what it is about to install: read
    /// validation alone is the worst shape this rule could have, because the
    /// damage is committed by the one component that could have prevented it
    /// and discovered by every component that cannot.
    ///
    /// **`version` gates the DEMAND and never the contradiction.** A record
    /// written before the rule existed may honestly carry no cause, and that is
    /// history rather than damage. But nothing ever wrote a `succeeded` record
    /// carrying a cancellation cause, or a bound outside the vocabulary, at any
    /// version — so those stay refused whatever the bytes claim to be.
    public static func decoded(state: DispatchState, version: Int,
                               timeoutLimit: String?, timeoutPhase: String?,
                               cancellationCause: String?) throws(Invalid) -> TerminalCause? {
        let demanded = version >= versionThatDemandsACause
        switch state {
        case .timedOut:
            guard cancellationCause == nil else {
                throw .stateCannotCarryACause(state)
            }
            guard let spelling = timeoutLimit else {
                guard demanded else { return nil }
                throw .stateNeedsACause(state)
            }
            guard let limit = TimeoutLimit(rawValue: spelling) else {
                throw .boundOutsideVocabulary(spelling)
            }
            guard limit == .turn else {
                guard timeoutPhase == nil else { throw .boundHasNoPhases(limit) }
                return .timedOut(limit: limit, phase: nil)
            }
            guard let phaseSpelling = timeoutPhase else {
                guard demanded else { return .timedOut(limit: limit, phase: nil) }
                throw .perTurnBoundNeedsAPhase
            }
            guard let phase = TimeoutPhase(rawValue: phaseSpelling) else {
                throw .phaseOutsideVocabulary(phaseSpelling)
            }
            return .timedOut(limit: limit, phase: phase)
        case .cancelled:
            guard timeoutLimit == nil, timeoutPhase == nil else {
                throw .stateCannotCarryACause(state)
            }
            guard let spelling = cancellationCause else {
                guard demanded else { return nil }
                throw .stateNeedsACause(state)
            }
            guard let cause = CancellationCause(rawValue: spelling) else {
                throw .causeOutsideVocabulary(spelling)
            }
            return .cancelled(cause)
        default:
            // The opposite mistake, and it is just as bad. Four of the endings
            // say everything they mean in one word, and demanding a cause from
            // them would make every record already on a user's disk unreadable.
            guard timeoutLimit == nil, timeoutPhase == nil, cancellationCause == nil else {
                throw .stateCannotCarryACause(state)
            }
            return nil
        }
    }

    /// How this cause is stored, as the three fields a reader validates.
    /// camelCase, matching `verdictState` and `sawEOF`; the record LINES a
    /// caller reads stay kebab, which is a different surface and always has been.
    var stored: (timeoutLimit: String?, timeoutPhase: String?, cancellationCause: String?) {
        switch self {
        case let .timedOut(limit, phase): (limit.rawValue, phase?.rawValue, nil)
        case let .cancelled(cause): (nil, nil, cause.rawValue)
        }
    }
}

// MARK: The live conversation on a record

/// What a record knows about the conversation it is holding.
///
/// Present only for an interactive dispatch. A one-shot dispatch has no turns
/// to report, and a build that gave every record a `current-turn: 1` would be
/// inventing a conversation nobody had.
public struct LiveSession: Equatable, Sendable {
    /// The driver this dispatch FROZE, so a configuration reload cannot change
    /// a live session's protocol underneath it — the same discipline as the
    /// configuration snapshot, one layer down.
    public let driver: SessionDriver
    /// The turn the conversation is on. The initial task IS turn 1, explicitly:
    /// there is no absent, zero, wildcard or latest shortcut, because every one
    /// of those is the ambiguity the expected turn exists to remove.
    public var currentTurn: Int
    /// The last turn that really succeeded. True evidence that survives every
    /// ending after it — a terminal cancellation does not reach back and
    /// rewrite a conversation that really happened.
    public var lastSuccessfulTurn: Int?
    /// How far the current turn's reply got. `nil` for turn 1, which the
    /// dispatch itself delivered.
    public var inputTransfer: InputTransfer?

    public init(driver: SessionDriver, currentTurn: Int = 1,
                lastSuccessfulTurn: Int? = nil, inputTransfer: InputTransfer? = nil) {
        self.driver = driver
        self.currentTurn = currentTurn
        self.lastSuccessfulTurn = lastSuccessfulTurn
        self.inputTransfer = inputTransfer
    }
}

/// Why a conversation tool did nothing. FOUR CAUSES, FOUR DISTINCT REFUSALS:
/// a build that refused everything with one message would be telling a caller
/// to re-read a conversation whose turn numbering they had simply got wrong.
public enum TurnRefusal: Error, Equatable, Sendable {
    /// The session has moved past the turn named. A real turn, and over.
    case staleTurn(named: Int, awaiting: Int)
    /// A turn number never minted — zero, negative, or beyond the current one.
    /// NOT stale: these are not turns the session has left behind, they are
    /// turns that never existed.
    case unknownTurn(named: Int, current: Int)
    /// Present, and not an integer. `latest`, `current`, `any` and `*` are all
    /// shortcuts whose whole appeal is saving a caller from knowing which turn
    /// they are answering — which is the ambiguity the expected turn removes,
    /// reintroduced as a convenience.
    case malformedTurn(String)
    /// The dispatch is not holding a conversation at all.
    case notASession(DispatchID)
    /// The worker has gone. `needs_input` is not an alias for `awaiting_input`,
    /// and a caller replying here would be answering a worker that exited.
    case sessionOver(DispatchID, state: DispatchState)
    /// A turn is already being delivered or executed. A second reply is
    /// REFUSED, never queued: queuing would make cowork the owner of an
    /// ordering nobody asked it to keep.
    case turnInFlight(DispatchID, turn: Int)
    /// This process cannot supply the driver the dispatch froze. Refusing by
    /// name is the only answer that leaves the conversation intact — framing
    /// turn N under another protocol delivers a message nobody sent.
    case driverUnavailable(String)
    /// The message is over the bound a single frame may carry, and it is
    /// refused BEFORE durable admission so the request itself cannot become
    /// the resource attack.
    case messageOversized(bytes: Int, limit: Int)
    /// The admission could not be written down, so nothing was released. Its
    /// own case rather than borrowed from one of the above, because it is not
    /// the caller's mistake and nothing about the turn they named was wrong —
    /// a frame handed to a worker on an admission no reader can see would be a
    /// turn nothing could later account for.
    case couldNotBeRecorded(String)
    /// The conversation's turn numbering cannot advance. Only reachable from a
    /// record carrying a turn no writer of this build could have produced, and
    /// refused rather than trapped: an overflow would take the station down
    /// with every other dispatch's worker still running.
    case turnCountExhausted(DispatchID, at: Int)

    /// Refused BY NAME, so a caller branches on the cause without reading
    /// English — and so four causes stay four answers.
    public var message: String {
        switch self {
        case let .staleTurn(named, awaiting):
            "staleTurn: turn \(named) was claimed and is over; this session awaits turn \(awaiting)"
        case let .unknownTurn(named, current):
            "unknownTurn: turn \(named) was never minted; the initial task is turn 1 "
                + "and this session is on turn \(current)"
        case let .malformedTurn(spelling):
            "malformedTurn: `\(spelling)` is a word where a turn id belongs; expected_turn_id "
                + "is an integer, and there is no latest, current or wildcard turn"
        case let .notASession(id):
            "notASession: \(id.value) is not an interactive dispatch, so it holds no conversation"
        case let .sessionOver(id, state):
            "sessionOver: \(id.value) is \(state.rawValue); there is no worker left to answer"
        case let .turnInFlight(id, turn):
            "turnInFlight: turn \(turn) of \(id.value) is still being delivered or run; "
                + "a second reply is refused rather than queued"
        case let .driverUnavailable(driver):
            "driverUnavailable: this cowork cannot supply \(driver), which is the driver "
                + "the dispatch froze; it refuses rather than reframing the conversation"
        case let .messageOversized(bytes, limit):
            "messageOversized: a reply of \(bytes) bytes is over the \(limit)-byte bound "
                + "one framed message may carry"
        case let .couldNotBeRecorded(because):
            "couldNotBeRecorded: the turn was not written down, so nothing was released "
                + "to the worker: \(because)"
        case let .turnCountExhausted(id, at):
            "turnCountExhausted: \(id.value) records turn \(at) and cannot mint another; "
                + "no build of cowork writes a conversation that long, so this record "
                + "is not one a reply may be admitted against"
        }
    }
}

/// What one framed message may carry, in UTF-8 bytes, measured on the RAW
/// message before session encoding.
///
/// Bounded in front of durable admission, the same discipline the list filter's
/// bounds keep in front of the record walk. Generous for a real turn of
/// conversation and far under anything that could be a payload.
public enum SessionBound {
    public static let messageBytes = 1 << 20
}
