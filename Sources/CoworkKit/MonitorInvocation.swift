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
    /// The tokens are POSITIONAL and come first, so they are read until the
    /// first word that looks like a flag. A token repeated is refused rather
    /// than folded: a caller who named one dispatch twice believes they are
    /// watching two, and a stream that silently agreed would be answering a
    /// question nobody asked.
    public static func parse(_ arguments: [String]) -> Parsed {
        guard arguments.first == "monitor" else { return .usage }

        var tokens: [String] = []
        var index = 1
        while index < arguments.count, !arguments[index].hasPrefix("--") {
            let token = arguments[index]
            guard !token.isEmpty, !tokens.contains(token) else { return .usage }
            tokens.append(token)
            index += 1
        }

        var root: String?
        var session: String?
        var bound: TimeInterval?
        var every: TimeInterval?
        var include: Set<MonitorFact>?
        var emit: MonitorEncoding?

        while index < arguments.count {
            // Every flag takes a value, and a flag said twice is refused rather
            // than resolved by position. First-wins and last-wins are both
            // defensible, which is exactly why neither may be assumed.
            guard index + 1 < arguments.count else { return .usage }
            let value = arguments[index + 1]
            switch arguments[index] {
            case "--records":
                guard root == nil, !value.isEmpty else { return .usage }
                root = value
            case "--session":
                guard session == nil, !value.isEmpty, !value.hasPrefix("--") else {
                    return .usage
                }
                session = value
            case "--for":
                guard bound == nil, let parsed = seconds(value), parsed >= 0 else { return .usage }
                bound = parsed
            case "--every":
                // Strictly positive: zero would restate progress as fast as the
                // record is polled and drown the events between the lines.
                guard every == nil, let parsed = seconds(value), parsed > 0 else { return .usage }
                every = parsed
            case "--include":
                guard include == nil, let parsed = facts(value) else { return .usage }
                include = parsed
            case "--emit":
                guard emit == nil, let parsed = MonitorEncoding(rawValue: value) else { return .usage }
                emit = parsed
            default:
                // Refused BY NAME rather than skipped. A flag this build ignores
                // is a caller who believes they asked for something.
                return .usage
            }
            index += 2
        }

        guard let root else { return .usage }
        // EXACTLY ONE WAY OF SAYING WHAT TO WATCH. Tokens and a session together
        // would be a command with two answers to the same question, and neither
        // choosing one nor unioning them is something the caller asked for.
        guard tokens.isEmpty == (session != nil) else { return .usage }

        return .invocation(MonitorInvocation(
            tokens: tokens, root: root, session: session, bound: bound,
            every: every ?? 60, include: include ?? MonitorFact.progress, emit: emit ?? .text))
    }

    /// A comma-separated set, closed. A name this build does not serve is
    /// refused rather than dropped: a typo that silently selected nothing looks
    /// exactly like a worker that went quiet, and the caller debugs the wrong
    /// program.
    private static func facts(_ text: String) -> Set<MonitorFact>? {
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
