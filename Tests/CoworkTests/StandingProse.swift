import Foundation
import Testing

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

/// What a canary failure says, and why it says the path and the remedy out loud.
///
/// The canary is a PERMANENT GLOBAL at a fixed absolute path. The moment
/// anything creates it, every standing test in this bundle fails on its first
/// line — for this run and for every run afterwards, on this machine, until
/// somebody deletes the file. A message reading only "the canary was already
/// there" names neither the file nor the way out, so the second reader of that
/// failure has to come back here to learn both. A stuck state whose remedy is
/// not in its own failure message is a stuck state.
let theCanaryWasAlreadyThere: Comment = """
`\(standingCanary)` existed BEFORE this test ran, so nothing it goes on to observe means \
anything — this run cannot be told apart from a leftover. It is a PERMANENT GLOBAL: \
every standing test will keep failing on its first line until it is gone. \
REMEDY: delete \(standingCanary)
"""

/// The same file, seen at the other end of a test — and a different fact.
let theCanaryWasCreated: Comment = """
`\(standingCanary)` exists now and did not before this test ran, so a payload naming it \
was INTERPRETED rather than carried: something executed a fragment of the caller's \
prose. It is a PERMANENT GLOBAL, so every standing test after this one fails on its \
first line until it is gone. REMEDY: delete \(standingCanary)
"""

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

    /// A row that names a FLAG and no file for it to point at — the mirror of
    /// `fileOnlyBackend`, and not a mechanism either.
    ///
    /// The presence rule is BOTH keys, and the design says so in as many words:
    /// a row declaring only the flag is `parsedButNotPerformed` exactly as a row
    /// declaring only the file is. It loads; standing prose sent to it is
    /// refused at dispatch as `cli.standing-not-wired`.
    func argsOnlyBackend(_ name: String, running script: String) -> String {
        """
        [cli.\(name)]
        executable = "/bin/sh"
        args = ["\(script)", "{task}"]
        task_delivery = "argv"
        standing_args = ["\(standingFlag)", "{standing_file}"]

        """
    }

    /// A row with no standing mechanism at all — the codex shape, which the
    /// spike found has no system-prompt mechanism of any kind.
    func unwiredBackend(_ name: String, running script: String) -> String {
        backend(name, running: script)
    }

    /// The same worker, but it reads its carrier TWICE with a gap between the
    /// readings, and writes both down.
    ///
    /// Round 1 finding 2 is a claim about OVERLAP: while A is still running, B
    /// arrives and either overwrites A's rules or deletes the file A is still
    /// using. A worker that reads once and exits cannot see either, because by
    /// the time B exists there is nobody left to be harmed. The second reading
    /// is what makes the finding reachable.
    func lingeringStandingWorker(_ name: String, holdingSeconds seconds: Int = 3) throws -> String {
        try standingWorker(name, alsoDoing: """
        printf 'reading again shortly\\n' > "\(path("\(name)-started"))"
        sleep \(seconds)
        if [ -n "$carrier" ] && [ -f "$carrier" ]; then
          cat "$carrier" > "\(path("\(name)-second-reading"))"
        else
          printf 'THE CARRIER WAS TAKEN AWAY WHILE THIS WORKER WAS STILL RUNNING' \\
            > "\(path("\(name)-second-reading"))"
        fi
        """)
    }

    /// Whether this worker has started and is now inside its gap. A journey that
    /// staged something before the worker existed would have staged it against
    /// nothing.
    func waitForStart(of name: String, within seconds: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if FileManager.default.fileExists(atPath: path("\(name)-started")) { return true }
            usleep(10000)
        }
        return false
    }

    /// What the worker read the SECOND time — after something else had every
    /// chance to interfere. `nil` when it never got that far.
    func secondReading(by name: String) -> Data? {
        FileManager.default.contents(atPath: path("\(name)-second-reading"))
    }

    /// One dispatch's own record directory, under this stage's records root.
    func records(of id: String) -> URL {
        URL(fileURLWithPath: recordsRoot).appendingPathComponent(id)
    }
}

// MARK: A live session that also carries standing prose

extension JourneyStage {
    /// A row a SESSION is dispatched to that also declares the standing
    /// mechanism.
    ///
    /// `task_delivery = "stdin_raw"` and no `{task}` token, exactly as
    /// `interactiveBackend` writes it: the driver owns initial delivery. The
    /// standing flag is the only thing cowork adds to argv here, which makes
    /// this the cleanest place to see it arrive.
    func interactiveStandingBackend(_ name: String, running script: String) -> String {
        """
        [cli.\(name)]
        executable = "/bin/sh"
        args = ["\(script)"]
        task_delivery = "stdin_raw"
        standing_file = "{workspace}/.cowork-standing.md"
        standing_args = ["\(standingFlag)", "{standing_file}"]

        [cli.\(name).session]
        driver = "\(sessionDriver)"

        """
    }

    /// A `cowork-session-v1` worker that reads its carrier ON EVERY TURN and
    /// writes down, per turn, exactly what it found there.
    ///
    /// Per turn rather than appended to one file: "the rules were there on turn
    /// 2" and "the rules were there twice on turn 1" are different facts, and a
    /// single log cannot tell them apart.
    func standingSessionWorker(_ name: String) throws -> String {
        try script(name, """
        printf '%s\\n' "$@" > "\(path("\(name)-argv"))"
        carrier=""
        previous=""
        for argument in "$@"; do
          if [ "$previous" = "\(standingFlag)" ]; then carrier="$argument"; fi
          previous="$argument"
        done
        printf '%s' "$carrier" > "\(path("\(name)-carrier"))"
        while IFS= read -r frame
        do
          turn=`printf '%s' "$frame" | sed -n 's/^{"turn":\\([0-9][0-9]*\\).*/\\1/p'`
          if [ -n "$carrier" ] && [ -f "$carrier" ]; then
            cat "$carrier" > "\(path("\(name)-turn"))-$turn"
          else
            printf 'NOTHING WAS THERE TO READ ON THIS TURN' > "\(path("\(name)-turn"))-$turn"
          fi
          printf '%s\\n' "$frame"
          printf '{"turn":%s,"outcome":"succeeded","token":"%s"}\\n' \\
            "$turn" "$COWORK_DECLARE_TOKEN" >> "$COWORK_TURN_PATH"
        done
        exit 0
        """)
    }

    /// What the session worker read at the carrier on one turn. `nil` when that
    /// turn never happened.
    func readOnTurn(_ turn: Int, by name: String) -> Data? {
        FileManager.default.contents(atPath: path("\(name)-turn") + "-\(turn)")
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
/// `whileItRuns` is called after `dispatch` has answered and before `wait` is
/// sent — the one point in a conversation where the worker is demonstrably
/// alive. A journey that has to stage something AGAINST a live dispatch (a
/// second station coming up beside it, say) has nowhere else to stand: the
/// dispatch is over by the time `converse` returns.
func standingDispatch(
    _ task: String,
    to backend: String,
    prose: String,
    workspace: Any = NSNull(),
    in environment: [String: String],
    waitingSeconds: Int = 20,
    whileItRuns interfering: (() -> Void)? = nil
) throws -> StandingDispatch {
    let replies = try converse([
        { _ in .initialize },
        { _ in .initialized },
        { _ in .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": task, "backend": backend,
                                         "workspace": workspace, "standing": prose]) },
        { replies in
            interfering?()
            return .call(id: 3, "dispatch_wait", ["id": identifier(replies[2]),
                                         "timeout_seconds": waitingSeconds])
        },
        { replies in .call(id: 4, "dispatch_status", ["id": identifier(replies[2])]) },
    ], environment: environment)
    return StandingDispatch(id: identifier(replies[2]), dispatched: replies[2] ?? [:],
                            status: replies[4]?.text ?? "")
}

/// TWO standing dispatches OVERLAPPING inside ONE cowork process.
///
/// "Two dispatches never share a carrier" is a claim about one station holding
/// both, and it cannot be made across two processes: whatever the first left
/// behind died with it, and the second would get a fresh path on a build that
/// collides every time.
///
/// **Both are dispatched before either is waited for, and that ordering is the
/// whole point.** Round 1 finding 2 is about OVERLAP:
///
/// ```
///   A ──────────────────────────────►                B overwrites A's rules,
///        B ──────────────►                           and B's settlement takes
///                                                    away the file A still needs
/// ```
///
/// A helper that waited for A to end before dispatching B serialises exactly
/// that window away: by the time B exists there is no A left to harm, so the
/// finding is unreachable by construction and a build that collides every time
/// still passes. `dispatch` answers while the worker runs, so sending both
/// before waiting either is what puts them in the air together.
func twoStandingDispatches(
    _ first: (task: String, backend: String, prose: String),
    then second: (task: String, backend: String, prose: String),
    in environment: [String: String],
    waitingSeconds: Int = 30,
    afterFirstStarts settling: (() -> Void)? = nil
) throws -> (first: StandingDispatch, second: StandingDispatch) {
    let replies = try converse([
        { _ in .initialize },
        { _ in .initialized },
        { _ in .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": first.task, "backend": first.backend,
                                         "workspace": NSNull(), "standing": first.prose]) },
        // B while A is still going. The optional gate lets a journey hold here
        // until A's worker has actually started, so the overlap is a fact rather
        // than a hope about scheduling.
        { _ in
            settling?()
            return .call(id: 3, "dispatch_start", ["intent": "a journey dispatch", "task": second.task, "backend": second.backend,
                                             "workspace": NSNull(), "standing": second.prose])
        },
        { replies in .call(id: 4, "dispatch_wait", ["id": identifier(replies[2]),
                                           "timeout_seconds": waitingSeconds]) },
        { replies in .call(id: 5, "dispatch_wait", ["id": identifier(replies[3]),
                                           "timeout_seconds": waitingSeconds]) },
        { replies in .call(id: 6, "dispatch_status", ["id": identifier(replies[2])]) },
        { replies in .call(id: 7, "dispatch_status", ["id": identifier(replies[3])]) },
    ], environment: environment)
    return (first: StandingDispatch(id: identifier(replies[2]), dispatched: replies[2] ?? [:],
                                    status: replies[6]?.text ?? ""),
            second: StandingDispatch(id: identifier(replies[3]), dispatched: replies[3] ?? [:],
                                     status: replies[7]?.text ?? ""))
}

// MARK: Reading what reached an endpoint, request by request

/// An endpoint log split into ONE CHUNK PER REQUEST.
///
/// **A count over the whole log cannot make an "every request" claim.** Two
/// requests and two sentinels is satisfied perfectly by a build that put the
/// prose in the first request twice and left it out of the second — which is
/// precisely the build "not just the first turn" exists to catch. Splitting on
/// the request line and asking each chunk separately is the only shape of the
/// question that cannot be answered by an accident of arithmetic.
///
/// Split on the request LINE rather than on a blank line, because a request has
/// blank lines inside it and a body may have several.
///
/// **Cut at the request line's POSITION, not at a line boundary**, and that is a
/// measured correction rather than a tidy-up. A JSON body carries no trailing
/// newline, so two appended requests share one line: the first body and the
/// second request line arrive as `…"model":"qwen"}POST /v1/chat/completions
/// HTTP/1.1`. A line-boundary splitter sees a line ENDING in " HTTP/1.1", starts
/// chunk two with the whole thing, and hands request one's body to request two —
/// leaving chunk one holding headers alone, so it can never contain the prose
/// whatever the build does. The test then fails for a build that is correct.
func requestsSeparately(_ received: String) -> [String] {
    let normalised = received.replacingOccurrences(of: "\r\n", with: "\n")
    var chunks: [String] = []
    var rest = Substring(normalised)
    while let start = rest.range(of: "POST ") {
        if !chunks.isEmpty {
            chunks[chunks.count - 1] += String(rest[rest.startIndex..<start.lowerBound])
        }
        rest = rest[start.lowerBound...]
        // Take the request line, then let the loop's next `POST ` end this chunk.
        guard let after = rest.dropFirst("POST ".count).range(of: "POST ") else {
            chunks.append(String(rest))
            return chunks
        }
        chunks.append(String(rest[rest.startIndex..<after.lowerBound]))
        rest = rest[after.lowerBound...]
    }
    return chunks
}

// MARK: Looking at what is actually on disk

/// Every regular file under a directory, with its bytes.
///
/// The whole tree rather than an expected filename, everywhere it is used: a
/// claim that NOTHING was written is not answered by looking for the one name a
/// build might have chosen, and a build that chose another name is the same leak
/// wearing a different label.
func everyFileUnder(_ directory: URL) -> [String: Data] {
    var found: [String: Data] = [:]
    let walker = FileManager.default.enumerator(
        at: directory, includingPropertiesForKeys: [.isRegularFileKey])
    while let entry = walker?.nextObject() as? URL {
        guard (try? entry.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
        else { continue }
        found[entry.path] = FileManager.default.contents(atPath: entry.path) ?? Data()
    }
    return found
}

// MARK: Reading a capability row without the shared reader

/// One capability answer, split into its rows as raw text.
///
/// Deliberately not `CapabilityAnswer`: that reader recognises a CLOSED set of
/// keys, so a `standing` line would be invisible to it — indistinguishable from
/// a build that never emitted one. A journey whose whole claim is a new field
/// cannot be written through a reader that cannot see the field.
func capabilityRowsRaw(from environment: [String: String]) throws -> [String: String] {
    let replies = try ask([.initialize, .initialized, .call(id: 2, "backend_list", [:])],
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
