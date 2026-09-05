import ArgumentParser
import Foundation

/// A class of PROGRESS fact a monitor states while the work is still going.
///
/// Endings are deliberately not here, and that absence is the contract. This
/// stream's first line tells its reader never to filter it or an ending can be
/// lost, so the selection a caller makes governs what is said WHILE WATCHING and
/// never what is said at the end. A vocabulary that could name an ending would
/// be a vocabulary that could silence one.
public enum MonitorFact: String, CaseIterable, Sendable {
    /// Transitions between states the work passes through, short of the ending.
    case state
    /// What the worker has written, per channel, and how long since it last did.
    case output
    /// What is known about the mirror itself: its liveness, and its silences.
    case mirror

    /// Every class there is, which is what a caller who named none receives.
    public static let progress: Set<MonitorFact> = Set(allCases)

    /// The word for "no progress at all". SPELLED OUT rather than expressed as
    /// an empty value, because an empty value is what a shell produces from an
    /// unset variable — and a caller who silenced every class by accident would
    /// watch a stream that looks wedged and blame the worker for it.
    static let silence = "none"
}

/// How the facts are encoded. The same facts either way: this is an encoding,
/// never a second dialect with its own vocabulary to drift apart from the first.
public enum MonitorEncoding: String, Sendable {
    /// Cowork's own lines, unchanged, and the default for that reason: every
    /// reader of this stream today keeps the bytes it already reads.
    case text
    /// One self-describing object per line, for a consumer that would otherwise
    /// have to parse prose. A panel, a status bar, a script — the stream is the
    /// product and this is the shape a program can build on.
    case jsonl
}

/// One command, fully decided before anything is watched.
///
/// A VALUE parsed outside the loop, for the reason the exit decision moved out
/// of it: a rule that exists only inside a running loop is a rule only a running
/// dispatch can test, and this one has more cases than any dispatch could
/// produce on demand.
public struct MonitorInvocation: Equatable, Sendable {
    /// The tokens named on the command line, in the order they were given.
    ///
    /// A LIST rather than one string, because one agent runs many workers and
    /// thirteen shells watching thirteen dispatches is thirteen streams nobody
    /// reads. Empty exactly when `session` was given instead.
    public let tokens: [String]
    /// Every dispatch a SESSION started, named by the lineage root
    /// `dispatch_list scope: session` already filters on. `nil` when tokens were
    /// named instead; never both, because a command that meant two things would
    /// have to choose one and the caller would not know which.
    public let session: String?
    public let root: String
    /// A clock the CALLER supplied, and the only thing that can stop a watch
    /// short of an ending. Absent by default: the command watches to the end.
    public let bound: TimeInterval?
    /// How often progress is stated. The default is the minute this command
    /// shipped with — right for a durable log, far too slow for anything with a
    /// human in front of it.
    public let every: TimeInterval
    public let include: Set<MonitorFact>
    public let emit: MonitorEncoding

    /// The one token, for the single-dispatch command that is still the common
    /// case. `nil` under a session watch, which names none.
    public var token: String? { tokens.first }

    /// Whether each line must name the dispatch it is about. A watch over one
    /// named dispatch says nothing extra — every line is about the same worker
    /// and the header already said which — and its bytes stay what shipped.
    public var naming: Bool { session != nil || tokens.count > 1 }

    public init(tokens: [String], root: String, session: String? = nil,
                bound: TimeInterval? = nil,
                every: TimeInterval = 60, include: Set<MonitorFact> = MonitorFact.progress,
                emit: MonitorEncoding = .text) {
        self.tokens = tokens
        self.session = session
        self.root = root
        self.bound = bound
        self.every = every
        self.include = include
        self.emit = emit
    }

    public init(token: String, root: String, bound: TimeInterval? = nil,
                every: TimeInterval = 60, include: Set<MonitorFact> = MonitorFact.progress,
                emit: MonitorEncoding = .text) {
        self.init(tokens: [token], root: root, session: nil, bound: bound,
                  every: every, include: include, emit: emit)
    }

    public enum Parsed: Equatable, Sendable {
        case invocation(MonitorInvocation)
        /// Said rather than guessed at. Every fault below is a usage fault, and
        /// none of them is recovered by cowork choosing something for the
        /// caller — a value corrected on the caller's behalf is a command that
        /// did something other than what it said.
        case usage
    }

    /// The one narrow duration spelling, shared by both clocks: a number of
    /// seconds and the letter that names the unit. A bare number names no unit
    /// and a minute is a spelling cowork never mints, so both are refused
    /// rather than interpreted.
    static func seconds(_ text: String) -> TimeInterval? {
        guard text.count > 1, text.last == "s",
              let value = Double(text.dropLast()), value.isFinite else { return nil }
        return value
    }

    /// `monitor <token>… --records <root> [flags]`, or
    /// `monitor --session <root-id> --records <root> [flags]`.
    ///
    /// The words, parsed by the same declaration the binary parses them with.
    /// A caller holding argv and no process — a test, a caller re-reading a
    /// minted line — gets the value or `.usage`; the binary itself goes through
    /// `MonitorArguments` directly and is told WHAT was wrong, on stderr.
    public static func parse(_ arguments: [String]) -> Parsed {
        guard arguments.first == "monitor" else { return .usage }
        do {
            var asked = try MonitorArguments.parse(Array(arguments.dropFirst()))
            try asked.validate()
            return .invocation(try asked.invocation())
        } catch {
            // Help asked for, a flag unknown, a value malformed, a rule below
            // broken: every one is the caller's, and none is recovered by
            // cowork choosing something on the caller's behalf.
            return .usage
        }
    }

    /// A comma-separated set, closed. A name this build does not serve is
    /// refused rather than dropped: a typo that silently selected nothing looks
    /// exactly like a worker that went quiet, and the caller debugs the wrong
    /// program.
    static func facts(_ text: String) -> Set<MonitorFact>? {
        guard !text.isEmpty else { return nil }
        if text == MonitorFact.silence { return [] }
        var chosen: Set<MonitorFact> = []
        for name in text.split(separator: ",", omittingEmptySubsequences: false) {
            guard let fact = MonitorFact(rawValue: String(name)) else { return nil }
            chosen.insert(fact)
        }
        return chosen
    }
}

/// The monitor's flags, DECLARED. One declaration parses the command, describes
/// it under `--help`, and names the fault when it is refused.
///
/// Every value-taking flag collects EVERY spelling of itself so that a flag said
/// twice can be refused rather than resolved by position: first-wins and
/// last-wins are both defensible, which is exactly why neither may be assumed.
/// `unconditionalSingleValue` takes the next word whatever it looks like, so
/// `--session --for` arrives here as a session spelled `--for` and is refused
/// below by name rather than misread as two flags.
public struct MonitorArguments: ParsableArguments, Sendable {
    @Argument(help: ArgumentHelp(
        "The dispatch tokens to watch, as cowork minted them.",
        discussion: "Name tokens, or name a session with --session; never both."))
    public var tokens: [String] = []

    @Option(name: .customLong("records"), parsing: .unconditionalSingleValue,
            help: ArgumentHelp("The records root the dispatches live under.", valueName: "root"))
    var recordsSpellings: [String] = []

    @Option(name: .customLong("session"), parsing: .unconditionalSingleValue,
            help: ArgumentHelp("Watch every dispatch this session started, by its lineage root.",
                               valueName: "root-id"))
    var sessionSpellings: [String] = []

    @Option(name: .customLong("for"), parsing: .unconditionalSingleValue,
            help: ArgumentHelp("Stop watching after this long, spelled in seconds: 60s. Unbounded by default.",
                               valueName: "seconds"))
    var boundSpellings: [String] = []

    @Option(name: .customLong("every"), parsing: .unconditionalSingleValue,
            help: ArgumentHelp("How often progress is stated, spelled in seconds: 1s. Default 60s.",
                               valueName: "seconds"))
    var everySpellings: [String] = []

    @Option(name: .customLong("include"), parsing: .unconditionalSingleValue,
            help: ArgumentHelp("Which progress facts are stated: a comma-separated set of state, output, mirror, or none. Endings are always stated.",
                               valueName: "facts"))
    var includeSpellings: [String] = []

    @Option(name: .customLong("emit"), parsing: .unconditionalSingleValue,
            help: ArgumentHelp("How lines are encoded: text or jsonl. Default text.", valueName: "encoding"))
    var emitSpellings: [String] = []

    public init() {}

    public mutating func validate() throws {
        for token in tokens where token.isEmpty {
            throw ValidationError("A token cannot be empty.")
        }
        if Set(tokens).count != tokens.count {
            throw ValidationError("A token was named twice. Name each dispatch once.")
        }
        for (flag, spellings) in [("--records", recordsSpellings), ("--session", sessionSpellings),
                                  ("--for", boundSpellings), ("--every", everySpellings),
                                  ("--include", includeSpellings), ("--emit", emitSpellings)]
        where spellings.count > 1 {
            throw ValidationError("'\(flag)' was said twice. Say it once.")
        }
        guard let root = recordsSpellings.first else {
            throw ValidationError("Missing expected argument '--records <root>'.")
        }
        if root.isEmpty { throw ValidationError("'--records' cannot be empty.") }
        if let session = sessionSpellings.first, session.isEmpty || session.hasPrefix("--") {
            throw ValidationError("'--session' needs a lineage root, not '\(session)'.")
        }
        if tokens.isEmpty == (sessionSpellings.first == nil) {
            throw ValidationError(
                "Name the tokens to watch, or a session with '--session'; exactly one of the two.")
        }
        if let text = boundSpellings.first, MonitorInvocation.seconds(text).map({ $0 >= 0 }) != true {
            throw ValidationError("'--for' takes a number of seconds spelled with its unit, like 60s, not '\(text)'.")
        }
        if let text = everySpellings.first, MonitorInvocation.seconds(text).map({ $0 > 0 }) != true {
            throw ValidationError("'--every' takes a positive number of seconds spelled with its unit, like 1s, not '\(text)'.")
        }
        if let text = includeSpellings.first, MonitorInvocation.facts(text) == nil {
            throw ValidationError(
                "'--include' takes a comma-separated set of \(MonitorFact.allCases.map(\.rawValue).joined(separator: ", ")) or none, not '\(text)'.")
        }
        if let text = emitSpellings.first, MonitorEncoding(rawValue: text) == nil {
            throw ValidationError("'--emit' takes text or jsonl, not '\(text)'.")
        }
    }

    /// The value, once `validate()` has passed. Throws only if it was not run,
    /// which the parser guarantees it was.
    public func invocation() throws -> MonitorInvocation {
        guard let root = recordsSpellings.first else {
            throw ValidationError("Missing expected argument '--records <root>'.")
        }
        return MonitorInvocation(
            tokens: tokens, root: root, session: sessionSpellings.first,
            bound: boundSpellings.first.flatMap(MonitorInvocation.seconds),
            every: everySpellings.first.flatMap(MonitorInvocation.seconds) ?? 60,
            include: includeSpellings.first.flatMap(MonitorInvocation.facts) ?? MonitorFact.progress,
            emit: emitSpellings.first.flatMap(MonitorEncoding.init(rawValue:)) ?? .text)
    }
}
