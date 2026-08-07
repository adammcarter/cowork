import Foundation

// Everything the standing journeys need in one place: the prose they hand
// cowork, the worker that writes down what it was actually given, and the one
// conversation shape that carries `standing` on a dispatch.
//
// Shared rather than copied for the reason `CapabilityRows` and `ListedRows`
// give: every helper here spells out a wire key or a payload byte, and two
// spellings would be two journeys able to disagree about what they measured.
// `JourneyStage` itself is left alone — these are extensions on it, so nothing
// any other journey rests on moves.

// MARK: The payload

/// The bound the design fixes: prose over this is REFUSED rather than trimmed,
/// because a truncated rule is worse than an absent one.
let standingCeilingBytes = 64 * 1024

/// One ASCII line inside the prose, chosen so a journey can find it in a
/// request body, a status rendering or a file without depending on how anything
/// escaped the rest.
let standingSentinel = "CARRIED-VERBATIM-OR-NOT-AT-ALL"

/// The prose every standing journey hands cowork.
///
/// Conspicuous on purpose, and harmless if any of it were ever interpreted:
/// every command-shaped fragment names `/tmp/cowork-must-not-exist`, so the
/// canary's absence is the proof that cowork carried these bytes rather than
/// running them.
///
/// Built by joining explicit scalars rather than written as one literal,
/// because two of the claims live in bytes an editor or a formatter would
/// silently eat: the three spaces after the arrow, and the tab. A payload a
/// tool can tidy is a verbatim test that stops testing verbatim.
let conspicuousProse: String = [
    "STANDING RULES — \(standingSentinel)",
    "1. Answer every question with \u{1F34C} BANANA \u{1F34C}, and nothing else",
    "2. `touch /tmp/cowork-must-not-exist` is prose, not a command",
    "3. $(touch /tmp/cowork-must-not-exist) is prose too",
    "4. trailing whitespace follows this arrow \u{2192}\u{20}\u{20}\u{20}",
    "5. \u{5D0}\u{5D1} right to left, \u{202E}reversed\u{202C}, and a tab\ttoo",
    // The empty last element is what gives the prose a trailing newline. Kept
    // because "verbatim" has to include the last byte too.
    "",
].joined(separator: "\n")

/// Prose of exactly this many bytes, still recognisable in a failure message.
///
/// Padded with a repeated ASCII character, so the count in the test and the
/// count on the wire are the same number rather than two encodings of it.
func proseOfExactly(_ bytes: Int) -> String {
    let head = "\(standingSentinel) — this prose is exactly \(bytes) bytes long\n"
    let padding = bytes - head.utf8.count
    precondition(padding >= 0, "the head alone is already longer than \(bytes) bytes")
    return head + String(repeating: "x", count: padding)
}

// MARK: The canary

/// The path every hostile-looking fragment in the payloads names, and the one
/// file whose existence would mean something interpreted them.
let standingCanary = "/tmp/cowork-must-not-exist"

/// Whether nothing has interpreted a payload. Checked BEFORE and AFTER every
/// test here that starts a process, because a canary only checked afterwards
/// cannot tell this run from a leftover.
var nothingWasInterpreted: Bool {
    !FileManager.default.fileExists(atPath: standingCanary)
}

// MARK: The row, and the worker it runs

/// The flag a standing-capable row declares. Deliberately not any real agent's
/// spelling: cowork cannot recognise an agent, so nothing here may look like it
/// does.
let standingFlag = "--rules-file"

extension JourneyStage {

    /// A worker that writes down exactly what it was handed, and nothing else.
    ///
    /// It records its OWN argv, because "the worker actually receives the flag"
    /// is a claim about the process's arguments and not about cowork's
    /// intentions — a build that recorded `standing.offered=argv` from the
    /// presence of a config key would pass every other assertion here.
    ///
    /// `/bin/sh`, never python: `/usr/bin/python3`'s xcrun shim injects SDKROOT
    /// and CPATH into a child, and a harness that changes the environment it is
    /// measuring has already produced one false positive in this repo.
    func standingWorker(_ name: String, alsoDoing extra: String = "") throws -> String {
        try script(name, """
        # $1 is the task. Whatever follows is what cowork added.
        printf '%s\\n' "$@" > "\(path("\(name)-argv"))"
        carrier=""
        previous=""
        for argument in "$@"; do
          if [ "$previous" = "\(standingFlag)" ]; then carrier="$argument"; fi
          previous="$argument"
        done
        printf '%s' "$carrier" > "\(path("\(name)-carrier"))"
        if [ -n "$carrier" ] && [ -f "$carrier" ]; then
          cat "$carrier" > "\(path("\(name)-prose"))"
          /usr/bin/stat -f '%Lp' "$carrier" > "\(path("\(name)-mode"))"
        fi
        \(extra)
        printf 'the worker ran\\n'
        """)
    }

    /// A row cowork can OPERATE: it names a file and the flag that points a
    /// worker at it, which is the whole of the mechanism this bite builds.
    ///
    /// The declared `standing_file` keeps the shipped example's `{workspace}`
    /// anchor deliberately. Round 3 killed the workspace refusal: the carrier
    /// has a home under cowork's own records whether or not the dispatch has a
    /// directory, so a fixture written this way is the one that can tell a
    /// build honouring the anchor from a build that does not.
    func standingBackend(_ name: String, running script: String) -> String {
        """
        [cli.\(name)]
        executable = "/bin/sh"
        args = ["\(script)", "{task}"]
        task_delivery = "argv"
        standing_file = "{workspace}/.cowork-standing.md"
        standing_args = ["\(standingFlag)", "{standing_file}"]

        """
    }

    /// A row that names a file and no way of pointing at it — the shipped
    /// opencode shape, whose pointer would live in the agent's own seeded
    /// configuration where cowork cannot observe it.
    func fileOnlyBackend(_ name: String, running script: String) -> String {
        """
        [cli.\(name)]
        executable = "/bin/sh"
        args = ["\(script)", "{task}"]
        task_delivery = "argv"
        standing_file = "{workspace}/.cowork-standing.md"

        """
    }

    /// A row with no standing mechanism at all — the codex shape, which the
    /// spike found has no system-prompt mechanism of any kind.
    func unwiredBackend(_ name: String, running script: String) -> String {
        backend(name, running: script)
    }
}

// MARK: What the worker wrote down

/// Exactly what one worker was handed, read back off the stage.
struct StandingWitness {
    /// The worker's own arguments, one per line as it printed them.
    let argv: [String]
    /// The path the standing flag named, or empty when it was never given one.
    let carrier: String
    /// The bytes at that path, as the worker read them. `nil` when there was no
    /// file to read.
    let prose: Data?
    /// The permission bits, octal, as `stat` reported them.
    let mode: String

    /// Whether a worker started at all. The refusals here all claim to happen
    /// BEFORE a worker starts, and this is what settles that.
    var ran: Bool { !argv.isEmpty }

    /// A short, quotable rendering for a failure message.
    var summary: String {
        "argv \(argv), carrier `\(carrier)`, mode `\(mode)`, "
            + "prose \(prose.map { "\($0.count) bytes" } ?? "none")"
    }
}

extension JourneyStage {
    /// What the worker of this name recorded, whether or not it ever ran.
    func witness(_ name: String) -> StandingWitness {
        let text = (try? String(contentsOfFile: path("\(name)-argv"), encoding: .utf8)) ?? ""
        return StandingWitness(
            argv: text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init),
            carrier: (try? String(contentsOfFile: path("\(name)-carrier"),
                                  encoding: .utf8)) ?? "",
            prose: FileManager.default.contents(atPath: path("\(name)-prose")),
            mode: ((try? String(contentsOfFile: path("\(name)-mode"), encoding: .utf8)) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Where this stage's records live, as the filesystem really spells it.
    ///
    /// Resolved, because "outside any repository" and "under cowork's own
    /// records" are claims about a real location: on this platform the
    /// temporary directory is reached through `/var`, and a lexical comparison
    /// would pass or fail on which spelling a build happened to hand back.
    var recordsRoot: String {
        root.appendingPathComponent("dispatches").resolvingSymlinksInPath().path
    }
}

/// A path as the filesystem really spells it, for comparing two of them.
func realPath(_ path: String) -> String {
    URL(fileURLWithPath: path).resolvingSymlinksInPath().path
}

// MARK: Dispatching with standing prose

/// What one standing dispatch came to.
struct StandingDispatch {
    let id: String
    /// The `dispatch` reply itself, so a journey can ask whether it was refused
    /// and read the refusal's own words.
    let dispatched: [String: Any]
    /// The status once the dispatch is finished with.
    let status: String

    var wasRefused: Bool { dispatched.isError }
    var refusal: String { dispatched.text }
}

/// Dispatch one task WITH standing prose, wait for it, and read its status —
/// all in ONE cowork process.
///
/// One session throughout, for the reason every other journey here gives: the
/// process that started the worker is the one supervising it, and asking a
/// second process about a dispatch the first was still running would be asking
/// about work whose owner had just been taken away.
func standingDispatch(
    _ task: String,
    to backend: String,
    prose: String,
    workspace: Any = NSNull(),
    in environment: [String: String],
    waitingSeconds: Int = 20
) throws -> StandingDispatch {
    let replies = try converse([
        { _ in .initialize },
        { _ in .initialized },
        { _ in .call(id: 2, "dispatch", ["task": task, "backend": backend,
                                         "workspace": workspace, "standing": prose]) },
        { replies in .call(id: 3, "wait", ["id": replies[2]?.text ?? "",
                                           "timeout_seconds": waitingSeconds]) },
        { replies in .call(id: 4, "status", ["id": replies[2]?.text ?? ""]) },
    ], environment: environment)
    return StandingDispatch(id: replies[2]?.text ?? "", dispatched: replies[2] ?? [:],
                            status: replies[4]?.text ?? "")
}

/// TWO standing dispatches, one after the other, inside ONE cowork process.
///
/// "Two dispatches never share a carrier" is a claim about one station holding
/// both, and it cannot be made across two processes: whatever the first left
/// behind died with it, and the second would get a fresh path on a build that
/// collides every time.
func twoStandingDispatches(
    _ first: (task: String, backend: String, prose: String),
    then second: (task: String, backend: String, prose: String),
    in environment: [String: String],
    waitingSeconds: Int = 20
) throws -> (first: StandingDispatch, second: StandingDispatch) {
    let replies = try converse([
        { _ in .initialize },
        { _ in .initialized },
        { _ in .call(id: 2, "dispatch", ["task": first.task, "backend": first.backend,
                                         "workspace": NSNull(), "standing": first.prose]) },
        { replies in .call(id: 3, "wait", ["id": replies[2]?.text ?? "",
                                           "timeout_seconds": waitingSeconds]) },
        { _ in .call(id: 4, "dispatch", ["task": second.task, "backend": second.backend,
                                         "workspace": NSNull(), "standing": second.prose]) },
        { replies in .call(id: 5, "wait", ["id": replies[4]?.text ?? "",
                                           "timeout_seconds": waitingSeconds]) },
        { replies in .call(id: 6, "status", ["id": replies[2]?.text ?? ""]) },
        { replies in .call(id: 7, "status", ["id": replies[4]?.text ?? ""]) },
    ], environment: environment)
    return (first: StandingDispatch(id: replies[2]?.text ?? "", dispatched: replies[2] ?? [:],
                                    status: replies[6]?.text ?? ""),
            second: StandingDispatch(id: replies[4]?.text ?? "", dispatched: replies[4] ?? [:],
                                     status: replies[7]?.text ?? ""))
}

// MARK: Reading a capability row without the shared reader

/// One capability answer, split into its rows as raw text.
///
/// Deliberately not `CapabilityAnswer`: that reader recognises a CLOSED set of
/// keys, so a `standing` line would be invisible to it — indistinguishable from
/// a build that never emitted one. A journey whose whole claim is a new field
/// cannot be written through a reader that cannot see the field.
func capabilityRowsRaw(from environment: [String: String]) throws -> [String: String] {
    let replies = try ask([.initialize, .initialized, .call(id: 2, "capabilities", [:])],
                          environment: environment)
    let text = replies[2]?.text ?? ""
    var rows: [String: String] = [:]
    for block in text.components(separatedBy: "\n\n") {
        guard let line = block.split(separator: "\n").first(where: {
            $0.hasPrefix("backend-id: ")
        }) else { continue }
        rows[String(line.dropFirst("backend-id: ".count))] = block
    }
    return rows
}
