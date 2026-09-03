import Foundation

/// WHAT COWORK SAYS ABOUT ITSELF WHILE IT WORKS, and the one rule that decides
/// what may never be in it.
///
/// Until now cowork's own troubles reached a caller as a refusal or not at all:
/// a worker spawned, a bound expired and a record that could not be sealed were
/// all invisible from the other side of the transport. The protocol has a place
/// for exactly this — a client sets a minimum level and the server sends
/// structured notifications — and these are the events cowork sends into it.
///
/// **THE RULE: a diagnostic carries cowork's OWN facts and nothing anybody else
/// wrote.** Cowork handles credentials it resolved, prose a caller sent, and
/// bytes a worker printed, and a log is a sink like any other (ADR 006 clause
/// 7). A build that logged "started `<task>` on `<backend>`" would put a
/// caller's prose on a channel the redactor never sees, and the first anybody
/// would know is a secret in somebody's client log.
///
/// **So the rule is STRUCTURAL rather than a discipline.** Every case below
/// carries only:
///
/// ```
///   DispatchID       cowork minted it
///   DispatchState    a closed vocabulary, this file's own
///   TimeoutLimit     a closed vocabulary, this file's own
///   Int              a count
/// ```
///
/// There is no `String` payload anywhere in `DiagnosticEvent`, so there is no
/// field a credential, a task or a worker's output could be placed in — not by
/// accident and not by a later edit that looked harmless. A test asserting the
/// absence of a planted secret is then measuring a property of the type rather
/// than the care of whoever wrote the call site.
///
/// **What is deliberately NOT here**: the reason a settlement failed. It is free
/// text from the store — a filesystem error, a path — and it already reaches the
/// record, where `dispatch_status` renders it to the one caller entitled to it.
/// The log says WHICH dispatch could not be settled and at what severity, which
/// is what a reader watching a session needs to know to go and look.
public enum DiagnosticEvent: Equatable, Sendable {
    /// Cowork read a configuration and is serving from it. The counts are the
    /// answer to "why can I not see my backend" without a round trip.
    case configurationLoaded(backends: Int, unrunnable: Int, roles: Int)
    /// A worker process now holds this dispatch's task.
    case workerSpawned(dispatch: DispatchID)
    /// This dispatch is over and its evidence has been written down.
    case workerReaped(dispatch: DispatchID, state: DispatchState)
    /// One of the measured bounds ran out and cowork ended the dispatch on it.
    /// A WARNING rather than information: nothing went wrong with cowork, and
    /// something a caller asked for did not finish.
    case boundExpired(dispatch: DispatchID, limit: TimeoutLimit)
    /// The ending is committed and the evidence for it could not be written.
    /// The record says why; this says that it happened, so a reader knows to
    /// look rather than discovering it later in a transcript that is not there.
    case settlementFaulted(dispatch: DispatchID)

    /// The event's name, as a closed word a client can branch on without
    /// reading English.
    public var name: String {
        switch self {
        case .configurationLoaded: "configuration.loaded"
        case .workerSpawned: "worker.spawned"
        case .workerReaped: "worker.reaped"
        case .boundExpired: "bound.expired"
        case .settlementFaulted: "settlement.faulted"
        }
    }

    /// How serious this is, decided HERE rather than at each call site: a level
    /// chosen where the event is emitted is a level two call sites can disagree
    /// about for one kind of event.
    public var level: DiagnosticLevel {
        switch self {
        case .configurationLoaded, .workerSpawned, .workerReaped: .info
        case .boundExpired: .warning
        case .settlementFaulted: .error
        }
    }

    /// The event's payload, as the fields a client reads.
    ///
    /// Derived from the case rather than assembled by the emitter, which is the
    /// other half of the structural rule: no call site chooses what goes into a
    /// log line, so no call site can put something there that should not be.
    public var fields: [String: DiagnosticField] {
        switch self {
        case let .configurationLoaded(backends, unrunnable, roles):
            ["backends": .count(backends),
             "unrunnable": .count(unrunnable),
             "roles": .count(roles)]
        case let .workerSpawned(dispatch):
            ["dispatch": .word(dispatch.value)]
        case let .workerReaped(dispatch, state):
            ["dispatch": .word(dispatch.value), "state": .word(state.rawValue)]
        case let .boundExpired(dispatch, limit):
            ["dispatch": .word(dispatch.value), "limit": .word(limit.rawValue)]
        case let .settlementFaulted(dispatch):
            ["dispatch": .word(dispatch.value)]
        }
    }
}

/// One field of a diagnostic: a word cowork minted or chose from a closed
/// vocabulary, or a count.
///
/// Two cases and no third. A `.text` case taking arbitrary prose is the shape
/// this type exists to refuse — it would be the hole the whole file is written
/// to close, and it would look perfectly reasonable in a diff.
public enum DiagnosticField: Equatable, Sendable {
    case word(String)
    case count(Int)
}

/// The severity levels the protocol defines, in order.
///
/// **Cowork owns the ordering**, because the transport's own level type has
/// none: it is a bare enumeration of eight names, and "is this at least as
/// serious as what the client asked for" is the only question the gate has. A
/// comparison written against a type with no `Comparable` conformance is a
/// comparison somebody re-derives at each call site, and the two derivations
/// disagree the day one of them is edited.
public enum DiagnosticLevel: String, Comparable, CaseIterable, Sendable {
    case debug
    case info
    case notice
    case warning
    case error
    case critical
    case alert
    case emergency

    /// Declaration order IS severity order, which is why the cases are not
    /// alphabetical and must not be sorted.
    private var severity: Int {
        Self.allCases.firstIndex(of: self) ?? 0
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.severity < rhs.severity
    }
}

/// The client's floor, and the only thing that decides whether cowork speaks.
///
/// **A server that logs at debug regardless of what it was asked for is a server
/// people turn off**, and then it is a server that says nothing at all when it
/// matters. The protocol gives the client the choice; this holds the choice and
/// answers one question about it.
///
/// **SILENT UNTIL ASKED, and that default was bought with a measured defect.**
/// The specification says a server MAY log before the client sets a level, and
/// this build first took it up at `info` so the feature would be visible to a
/// client that never asks. Running the suite found what that costs:
///
/// ```
///   TheAccountingKeepsItsFactsApartJourney
///   "Badly formed object around line 1, column 65538"
/// ```
///
/// A reply larger than the pipe's 64 KiB buffer cannot be written in one go, and
/// `StdioTransport.send` handles the short write by sleeping inside the actor —
/// which makes it RE-ENTRANT. A notification sent while a large reply is
/// half-written lands in the middle of it, and the client is handed a JSON
/// document with another message spliced through it. That is a fault in the
/// transport rather than here, and cowork cannot fix it from this side; what it
/// can do is not be the thing that triggers it.
///
/// So a client that never sends `logging/setLevel` is written to exactly as
/// often as it was before diagnostics existed: only in answer to a request.
/// **Asking for logs is asking for a second writer on the stream**, and that is
/// the client's decision to make rather than cowork's to make for it. Nothing
/// is lost by asking — one call, once, at any point in the session.
///
/// Behind a lock rather than in an actor: it is read on the path that emits an
/// event, which is synchronous by contract in the registry, and an actor would
/// make every emission a suspension point in code whose comments say nothing
/// there may suspend.
public final class DiagnosticGate: @unchecked Sendable {
    private let lock = NSLock()
    /// `nil` until the client has chosen — which is not a level, and must not be
    /// stored as one. A floor of `.emergency` would look like silence and would
    /// still send an emergency; this sends nothing at all.
    private var floor: DiagnosticLevel?

    public init(minimum: DiagnosticLevel? = nil) {
        floor = minimum
    }

    /// The client has chosen. Every later question is answered against this.
    public func set(_ level: DiagnosticLevel) {
        lock.withLock { floor = level }
    }

    /// What the gate would admit right now, or `nil` for a client that has not
    /// asked to hear anything.
    public var minimum: DiagnosticLevel? {
        lock.withLock { floor }
    }

    /// Whether an event this serious is sent.
    ///
    /// At least as serious as the floor, so a client asking for `warning` is
    /// sent warnings, errors and everything above them, and nothing below. A
    /// client that has asked for nothing is sent nothing.
    public func admits(_ level: DiagnosticLevel) -> Bool {
        lock.withLock {
            guard let floor else { return false }
            return level >= floor
        }
    }

    /// The same question about a whole event, so no caller has to remember that
    /// an event's level is the event's own business.
    public func admits(_ event: DiagnosticEvent) -> Bool {
        admits(event.level)
    }
}

/// Where a diagnostic goes.
///
/// **`say` may not suspend and may not block.** It is called from inside the
/// registry's own turn, on paths whose comments say in as many words that
/// nothing there may suspend — `claim` and `registerSpawn` both read, check and
/// install as one step. A sink that awaited the transport would couple a
/// dispatch's ending to whether a client is reading its stdout, which is a new
/// way for a worker's ending to be delayed by something that has nothing to do
/// with the worker.
public protocol DiagnosticSink: Sendable {
    func say(_ event: DiagnosticEvent)
}
