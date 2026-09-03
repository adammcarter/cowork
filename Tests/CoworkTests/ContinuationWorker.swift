import Foundation

// The staging every `follow_up` journey shares: workers that issue a
// continuation handle, backends that declare the continuation contract, and the
// vocabulary this RED set fixes for the tenth tool.
//
// Its own file rather than lines inside `JourneyStage`, on the rule the loop
// already keeps: the shared harness files belong to nobody, and a slice that
// edits one makes every other slice's journeys depend on its timing.

// MARK: The vocabulary this slice fixes

/// The words the design names, written down ONCE so twelve suites and eighteen
/// rows cannot drift into three spellings of one fact.
///
/// The design (`docs/superpowers/specs/2026-08-07-follow-up-design.md`) names
/// `attempt_of`, `continued`, `attempted`, `continuation=unwitnessed`,
/// `unwitnessed_after_acknowledged_backend_change` and
/// `follow_up.backend_changed` in its own prose. The remaining spellings here
/// are RED's, chosen in this repository's own status grammar — lower-case,
/// kebab-cased keys on `key: value` lines — because a refusal a caller cannot
/// branch on without parsing English is the thing ADR 016 clause 4 refuses.
enum Continuation {
    /// The lineage pointer. It is written the moment a follow-up is admitted,
    /// long before anything is witnessed, so it NEVER carries the word
    /// `continued` and no projection may derive continuation from it.
    static let pointer = "attempt-of"
    /// The witnessed verdict, and the only field that may say `continued`.
    static let verdict = "continuation"
    /// That cowork sent a handle back to the backend. The KEY, never the bytes.
    static let sent = "continuation-handle-sent"
    /// Whether a handle came back at all. Said either way, because "a handle
    /// came back" and "no handle came back" are different facts and a caller
    /// acts differently on them — and WHICH handle came back is answered by the
    /// verdict beside it, not by the bytes.
    static let returned = "continuation-handle-returned"
    /// That this dispatch issued a handle a successor can use. Emitted only
    /// when one exists, so its ABSENCE says none was issued.
    static let issued = "continuation-handle"

    /// The two words the three keys above may carry, and no third.
    ///
    /// **A handle is a CAPABILITY — anyone holding the bytes can resume that
    /// conversation — and ADR 003 clause 8 and ADR 016 clause 2 both say it is
    /// never returned by `status` or `output`. So the field says that a handle
    /// exists and stops.** Every distinction a caller acts on survives, because
    /// `continuation:` already separates *the same handle came back*
    /// (`continued`) from *a different one did* (`unwitnessed`):
    ///
    /// ```
    ///   present + continued     the conversation carried on
    ///   present + unwitnessed   something came back and it was not ours
    ///   absent                  nothing came back at all
    /// ```
    ///
    /// `absent` rather than the earlier `none`, so one key never carries words
    /// from two vocabularies — a reader branching on `present` should not have
    /// to know that its opposite is spelled differently.
    static let present = "present"
    static let absent = "absent"
    /// Whether this handle may ever be witnessed at all.
    ///
    /// It has ONE cause, not two. Round 5 argued for positive provenance — a
    /// registry of issuers proven to echo a handle back — and that was cut when
    /// RED found nothing in the product would ever add to such a registry, so
    /// `continued` was unreachable and the code computing it dead. What proves
    /// an issuer now is an acceptance row against the real agent, checked every
    /// build like every other row.
    ///
    /// So `unproven` means exactly one thing: this handle's chain crossed an
    /// acknowledged backend change, and every descendant inherits that for ever.
    static let provenance = "continuation-witness"

    /// The three values `continuation` may take, and no fourth.
    static let continued = "continued"
    static let unwitnessed = "unwitnessed"
    static let forfeited = "unwitnessed_after_acknowledged_backend_change"

    static let proven = "proven"
    static let unproven = "unproven"
}

/// Every refusal `follow_up` makes, by name. All before anything is launched.
///
/// `backendChanged` is the design's own spelling. The rest follow its grammar
/// because this repository refuses BY NAME everywhere else — `cli.standing-not-wired`,
/// `declare.wrong-token`, `cursorInvalid` — and an English-only refusal is one
/// no agent can turn into a question for its user.
enum FollowUpRefusal {
    static let notTerminal = "follow_up.predecessor_not_terminal"
    static let blocked = "follow_up.predecessor_blocked"
    static let noHandle = "follow_up.no_continuation_handle"
    static let backendNotVisible = "follow_up.backend_not_visible"
    static let backendChanged = "follow_up.backend_changed"
    static let workspaceGone = "follow_up.workspace_gone"
    static let endpoint = "follow_up.endpoint_has_no_continuation"
    /// The refusal every dispatch already makes, reached by the same route.
    static let emptyTask = "empty task"

    /// The argument a refused caller comes back with, having asked its user.
    static let override = "acknowledge_changed_backend"
    /// The two fingerprints a `backend_changed` refusal must publish, or the
    /// acknowledgement it names is one nobody could construct.
    static let predecessorFingerprint = "predecessor-fingerprint"
    static let currentFingerprint = "current-fingerprint"
}

// MARK: Conspicuous, inert payloads

/// A task or a line of output that is unmistakably this slice's and does
/// nothing. Every worker below is `printf` and `exit`; none of them can create
/// the canary, and the canary is asserted before and after regardless.
func followUpPayload(_ what: String) -> String { "FOLLOW-UP JOURNEY: \(what)" }

// MARK: Workers that issue a continuation handle

/// The four worker shapes this slice needs, as `/bin/sh` scripts.
///
/// Each is handed the task as `$1`. When cowork sends a handle back the resume
/// arguments follow it, so `$2` is the flag and `$3` is the handle — which is
/// exactly what makes the witness observable from a fixture: a worker that
/// echoes `$3` returns the handle it was given, and one that prints its own
/// returns a different one.
///
/// `/bin/sh` and never python: `/usr/bin/python3`'s xcrun shim injects
/// `SDKROOT` and `CPATH` into a child, and a harness that changes the
/// environment it is measuring produced a false positive here once already.
enum ContinuationWorkers {

    /// Every worker starts here: it SCANS its whole argument list for the
    /// handle rather than reading a fixed position.
    ///
    /// Deliberately, and it is not tidiness. The design never says where the
    /// resume arguments go in the argv, and a fixture that read `$3` would
    /// silently pin an ordering nobody decided — so a correct build that
    /// appended them after the workspace flags would fail these journeys for a
    /// reason about the harness. It matches both spellings the example
    /// configuration uses, because `resume_args` is one of the fields the
    /// fingerprint journeys deliberately change.
    private static let findingTheHandle = """
    resumed=""
    previous=""
    for argument in "$@"; do
      case "$previous" in
        --resume|-r) resumed="$argument" ;;
      esac
      previous="$argument"
    done
    """

    /// Issues a fixed handle on a fresh run, and ECHOES BACK whatever handle it
    /// is resumed with. A backend that really continued behaves this way — and
    /// so does one that merely returns a string, which is the whole reason
    /// equality alone cannot earn `continued`.
    static func echoing(_ handle: String, saying what: String) -> String {
        """
        \(findingTheHandle)
        if [ -n "$resumed" ]; then
          printf '{"session_id":"%s","text":"%s, resumed"}\\n' "$resumed" '\(what)'
        else
          printf '{"session_id":"%s","text":"%s, fresh"}\\n' '\(handle)' '\(what)'
        fi
        exit 0
        """
    }

    /// Issues a fixed handle on a fresh run and a DIFFERENT one on a resume:
    /// a worker that quietly started over. The witness must fail, and the
    /// handle it did return must be recorded beside the verdict.
    static func startingOver(_ handle: String, thenIssuing fresh: String,
                             saying what: String) -> String {
        """
        \(findingTheHandle)
        if [ -n "$resumed" ]; then
          printf '{"session_id":"%s","text":"%s, started over"}\\n' '\(fresh)' '\(what)'
        else
          printf '{"session_id":"%s","text":"%s, fresh"}\\n' '\(handle)' '\(what)'
        fi
        exit 0
        """
    }

    /// Starts over exactly as `startingOver` does, and writes down every
    /// argument it was handed on the way.
    ///
    /// The pair exists because the substituted handle stopped being SERVED.
    /// A caller is told a handle came back and told the witness failed; it is
    /// never handed the bytes. So "the handle a worker substituted was captured
    /// rather than thrown away" has to be proved where a handle is legitimately
    /// used — the argv of the NEXT launch — and that needs a fixture that both
    /// substitutes and records.
    static func startingOverAndRecordingItsArgv(
        to file: String, _ handle: String, thenIssuing fresh: String,
        saying what: String) -> String {
        """
        \(findingTheHandle)
        for argument in "$@"; do printf '%s\\n' "$argument" >> '\(file)'; done
        if [ -n "$resumed" ]; then
          printf '{"session_id":"%s","text":"%s, started over"}\\n' '\(fresh)' '\(what)'
          exit 0
        fi
        printf '{"session_id":"%s","text":"%s, fresh"}\\n' '\(handle)' '\(what)'
        exit 0
        """
    }

    /// The measured production shape of a DEAD handle: exit 1, ZERO bytes of
    /// stdout, and the reason on stderr. There is no completion object at all,
    /// so there is nothing that could carry a handle back.
    static func refusingTheHandle(_ handle: String, saying what: String) -> String {
        """
        \(findingTheHandle)
        if [ -n "$resumed" ]; then
          printf 'No conversation found with session ID: %s\\n' "$resumed" >&2
          exit 1
        fi
        printf '{"session_id":"%s","text":"%s, fresh"}\\n' '\(handle)' '\(what)'
        exit 0
        """
    }

    /// Issues a handle on a fresh run and then, on the resume, answers
    /// perfectly well and declares NO handle at all — exit zero, ordinary
    /// prose, nothing to compare. The sneakiest shape there is: the work
    /// succeeded and the continuation was never witnessed, and those are two
    /// different claims that must not be allowed to stand in for one another.
    static func losingTheHandle(_ handle: String, saying what: String) -> String {
        """
        \(findingTheHandle)
        if [ -n "$resumed" ]; then
          printf '{"text":"%s, answered with no handle at all"}\\n' '\(what)'
          exit 0
        fi
        printf '{"session_id":"%s","text":"%s, fresh"}\\n' '\(handle)' '\(what)'
        exit 0
        """
    }

    /// Writes every argument it was handed to a file, one per line, so a
    /// journey can see whether anything was launched at all — and, when
    /// something was, exactly what argv cowork built.
    ///
    /// A refusal that leaves this file absent is a refusal that happened before
    /// the launch, which is the whole claim of the refusal suite: `list` coming
    /// back empty would not prove it, because a build that spawned the worker
    /// and then refused would still have run the user's agent.
    static func recordingItsArgv(to file: String, issuing handle: String,
                                 saying what: String) -> String {
        """
        \(findingTheHandle)
        for argument in "$@"; do printf '%s\\n' "$argument" >> '\(file)'; done
        if [ -n "$resumed" ]; then
          printf '{"session_id":"%s","text":"%s, resumed"}\\n' "$resumed" '\(what)'
        else
          printf '{"session_id":"%s","text":"%s, fresh"}\\n' '\(handle)' '\(what)'
        fi
        exit 0
        """
    }

    /// Issues a handle and prints the value of one environment variable, so a
    /// journey can prove a configured entry really did reach the child — and
    /// then ask whether it also reached the RECORD, which it must not.
    static func reportingAnEntry(_ variable: String, issuing handle: String,
                                 saying what: String) -> String {
        """
        \(findingTheHandle)
        if [ -n "$resumed" ]; then
          printf '{"session_id":"%s","text":"%s, resumed"}\\n' "$resumed" '\(what)'
          exit 0
        fi
        printf '{"session_id":"%s","text":"%s"}\\n' '\(handle)' '\(what)'
        printf 'entry-length: %s\\n' "${#\(variable)}" >&2
        exit 0
        """
    }

    /// Says something perfectly ordinary and declares no handle at all. A
    /// backend with no continuation mechanism cannot be followed up, and can
    /// never earn `continued` by being quiet.
    static func issuingNothing(saying what: String) -> String {
        """
        printf '{"text":"%s, and no handle anywhere in it"}\\n' '\(what)'
        exit 0
        """
    }

    /// Declares `blocked` and exits ZERO, so nothing but the declaration can
    /// have produced the ending. A worker that stopped because it could not
    /// proceed is not a conversation to continue (ADR 016 clause 4).
    static func blocked(issuing handle: String, saying what: String) -> String {
        """
        printf '%s' '{"stop":"blocked","reason":"\(what)","token":"'"$COWORK_DECLARE_TOKEN"'"}' \
        > "$COWORK_DECLARE_PATH"
        printf '{"session_id":"%s","text":"%s"}\\n' '\(handle)' '\(what)'
        exit 0
        """
    }

    /// Stays alive long enough for a journey to ask about a predecessor that is
    /// still running. BOUNDED and trapped: an unbounded busy-wait once left 163
    /// orphans burning three cores, so this sleeps a fixed short time and dies
    /// on TERM rather than spinning.
    static func stillGoing(seconds: Int, saying what: String) -> String {
        """
        trap 'exit 143' TERM
        printf '%s\\n' '\(what), still going'
        sleep \(seconds) &
        wait $!
        exit 0
        """
    }
}

// MARK: Staging a backend that declares the continuation contract

extension JourneyStage {

    /// A worker as its OWN executable, so a journey can change what the
    /// executable IS without moving the path it is named by.
    ///
    /// The content digest is the fingerprint's answer to "the same executable",
    /// and metadata is not identity: device, inode, size and mtime can all be
    /// restored after a rewrite, and mtime is settable by anyone. A journey
    /// therefore has to be able to rewrite the same path with different bytes,
    /// which a shared `/bin/sh` cannot express.
    func continuationExecutable(_ name: String, _ body: String) throws -> String {
        let file = root.appendingPathComponent("\(name)")
        try "#!/bin/sh\n\(body)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: file.path)
        return file.path
    }

    /// A backend row that declares BOTH halves of the continuation contract:
    /// `continuation_field`, where the handle is read from, and `resume_args`,
    /// how it goes back. Every other value is a bare path or a bare word, so
    /// nothing here needs a TOML escape.
    ///
    /// Both keys, deliberately. A row naming only one declares a mechanism
    /// cowork cannot operate — and the design fingerprints both, because a
    /// build that changed where it READ the handle from while reporting an
    /// exact match is round 1's finding 4.
    func continuingBackend(
        _ name: String,
        running executable: String,
        continuationField: String = "session_id",
        resumeArgs: [String] = ["--resume", "{resume}"],
        arguments: [String] = ["{task}"],
        taskDelivery: String = "argv",
        workspaceArgs: [String] = [],
        environment: [String: String] = [:]
    ) -> String {
        var row = """
        [cli.\(name)]
        executable = "\(executable)"
        args = [\(arguments.map { "\"\($0)\"" }.joined(separator: ", "))]
        task_delivery = "\(taskDelivery)"
        continuation_field = "\(continuationField)"
        resume_args = [\(resumeArgs.map { "\"\($0)\"" }.joined(separator: ", "))]

        """
        if !workspaceArgs.isEmpty {
            row += "workspace_args = [\(workspaceArgs.map { "\"\($0)\"" }.joined(separator: ", "))]\n"
        }
        if !environment.isEmpty {
            row += "\n  [cli.\(name).env]\n"
            for key in environment.keys.sorted() {
                row += "  \(key) = \"\(environment[key]!)\"\n"
            }
            row += "\n"
        }
        return row
    }
}

// MARK: Driving the tenth tool

/// Dispatch under `environment`, wait for an ending, and answer with the
/// identifier and the status that settled it.
///
/// One session throughout, because the process that started the worker is the
/// one supervising it — and `drain` rather than `converse`, so cowork leaves
/// through the front door and the record on disk is one a SECOND cowork can
/// read as settled rather than as work whose owner was signalled away.
func dispatchedAndSettled(task: String, backend: String, workspace: Any = NSNull(),
                          in environment: [String: String]) throws -> (id: String, status: String) {
    let replies = try drain([
        { _ in .initialize },
        { _ in .initialized },
        { _ in .call(id: 2, "dispatch_start",
                     ["intent": "a journey dispatch", "task": task, "backend": backend, "workspace": workspace]) },
        { replies in .call(id: 3, "dispatch_wait",
                           ["id": identifier(replies[2]), "timeout_seconds": 20]) },
    ], environment: environment).replies
    return (identifier(replies[2]), replies[3]?.text ?? "")
}

/// Follow one dispatch up, wait for the new dispatch to end, and answer with
/// the tool's own reply and the status that settled it.
///
/// The reply is returned WHOLE rather than as an identifier, because half these
/// journeys are about a refusal — and a helper that read a refusal as an
/// identifier would send the next call after a dispatch nobody minted.
func followedUp(_ predecessor: String, task: String,
                acknowledging acknowledgement: [String: Any]? = nil,
                in environment: [String: String]) throws -> (reply: [String: Any],
                                                             status: String) {
    var arguments: [String: Any] = ["id": predecessor, "task": task,
                                    "intent": "a journey resume"]
    if let acknowledgement { arguments[FollowUpRefusal.override] = acknowledgement }
    let replies = try drain([
        { _ in .initialize },
        { _ in .initialized },
        { _ in .call(id: 2, "dispatch_resume", arguments) },
        { replies in .call(id: 3, "dispatch_wait",
                           ["id": identifier(replies[2]), "timeout_seconds": 20]) },
    ], environment: environment).replies
    let reply = replies[2] ?? [:]
    return (reply, reply.isError ? "" : (replies[3]?.text ?? ""))
}

/// One dispatch read back under a configuration that may since have changed.
///
/// `detail` is OPTIONAL and unset by default, so every one of the nineteen
/// journeys that already calls this sends the byte-identical call it always
/// sent. That is deliberate rather than tidy: several of them compare a
/// rendering captured before an operation with one captured after, and a helper
/// that quietly started asking for more would change both sides of a comparison
/// whose whole point is that nothing changed.
///
/// Pass `"with_full_task"` to read the exact task back. It is the only way to:
/// the default reply carries a bounded, escaped head, and a journey that needs
/// the caller's own bytes byte-for-byte has to ask for them by name.
func statusOf(_ id: String, in environment: [String: String],
              detail: String? = nil) throws -> String {
    var arguments: [String: Any] = ["id": id]
    if let detail { arguments["detail"] = detail }
    return try converse([
        { _ in .initialize },
        { _ in .initialized },
        { _ in .call(id: 2, "dispatch_status", arguments) },
    ], environment: environment)[2]?.text ?? ""
}

/// Whether any line COWORK wrote states this key at all, anywhere in the
/// rendering — the guard `fact` already keeps, so a worker echoing
/// `continuation: continued` on stdout cannot forge one.
func coworkStates(_ key: String, in text: String) -> Bool { states(key, in: text) }

/// Every dispatch the root holds, by identifier.
///
/// A refusal must leave the root exactly as it found it, and "`list` came back
/// empty" is not the same claim — a build that spawned the worker and then
/// refused would have run the user's agent whatever the listing said. This is
/// the cheap half of that proof; the argv file the workers write is the other.
func dispatchIDsListed(in environment: [String: String]) throws -> [String] {
    let page = try converse([
        { _ in .initialize },
        { _ in .initialized },
        { _ in .call(id: 2, "dispatch_list", ["scope": "global"]) },
    ], environment: environment)[2]?.text ?? ""
    return page.split(separator: "\n", omittingEmptySubsequences: false).compactMap {
        $0.hasPrefix("id: ") ? String($0.dropFirst(4)) : nil
    }
}

/// Whether anything was launched carrying this handle, read from the argv every
/// `recordingItsArgv` worker appends.
///
/// The refusals all claim to happen BEFORE anything launches, and this is what
/// makes that checkable rather than asserted: a handle in the argv means a
/// worker was handed one, whatever the record says afterwards.
func handleWasSent(_ handle: String, to argvFile: String) -> Bool {
    guard let bytes = FileManager.default.contents(atPath: argvFile) else { return false }
    return String(decoding: bytes, as: UTF8.self).contains(handle)
}

/// Every argument one launch was handed, in order, as the worker wrote them
/// down. Empty when nothing launched at all.
func argvHanded(to argvFile: String) -> [String] {
    guard let text = try? String(contentsOfFile: argvFile, encoding: .utf8) else { return [] }
    return text.split(separator: "\n", omittingEmptySubsequences: false)
        .dropLast().map(String.init)
}

/// Whether these exact handle bytes were handed to a worker under the flag that
/// introduces them.
///
/// **The layer at which a handle is legitimately allowed to exist, and the
/// reason the status field can stop carrying it.** `handleWasSent` asks only
/// whether the bytes appear somewhere in the argv, which a build that passed
/// them as a task or under the wrong flag would satisfy; this asks whether the
/// flag and its operand really are a pair, so a `--resume` with nothing behind
/// it and an operand behind the wrong flag both fail.
///
/// The POSITION of the pair in the argv is deliberately not asserted here —
/// that ordering is pinned once, on its own, in
/// `AFollowUpIsANewDispatchNotAnAmendmentJourney`, and a second copy of it would
/// fail these journeys for a reason about somebody else's rule.
func handleFollowedTheResumeFlag(_ handle: String, in argv: [String]) -> Bool {
    zip(argv, argv.dropFirst()).contains { $0.0 == "--resume" && $0.1 == handle }
}

/// The two fingerprints a `follow_up.backend_changed` refusal publishes.
///
/// A refusal that named neither would name an acknowledgement nobody could
/// construct, which is the same as offering no way through at all. Empty
/// strings when the refusal did not carry them — a caller in that position is
/// GUESSING, and a guessed acknowledgement is exactly what must be refused.
func fingerprints(in refusal: String) -> (predecessor: String, current: String) {
    (fact(FollowUpRefusal.predecessorFingerprint, in: refusal) ?? "",
     fact(FollowUpRefusal.currentFingerprint, in: refusal) ?? "")
}

/// The acknowledgement a refused caller comes back with, having asked its user.
/// It names the TRANSITION — the predecessor, what issued the handle, and what
/// would run now — because naming only the destination approves nothing.
func acknowledgement(predecessor: String, from: String, to: String) -> [String: Any] {
    ["predecessor": predecessor, "predecessor_fingerprint": from, "current_fingerprint": to]
}

/// Every byte under a records root, as one string, so a journey can ask
/// whether a secret reached the store — not merely whether it reached a
/// rendering.
func everythingUnder(_ root: String) -> String {
    guard let walk = FileManager.default.enumerator(atPath: root) else { return "" }
    var all = ""
    for case let entry as String in walk {
        let path = (root as NSString).appendingPathComponent(entry)
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &directory),
              !directory.boolValue else { continue }
        all += entry + "\n"
        if let bytes = FileManager.default.contents(atPath: path) {
            all += String(decoding: bytes, as: UTF8.self) + "\n"
        }
    }
    return all
}
