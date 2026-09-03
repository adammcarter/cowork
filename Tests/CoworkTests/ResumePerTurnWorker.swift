import Foundation

// The second reviewed session driver, written down here the way
// `SessionWorker.swift` writes down the first — because a driver is ONE
// REVIEWED UNIT owned by code, and configuration selects an identifier and
// authors nothing.
//
//   identity        resume-per-turn — a MECHANISM family, not a vendor. Any row
//                   that can be resumed at all speaks it
//   selected by     [cli.<name>.session] driver = "resume-per-turn"
//   transport       none held. ONE PROCESS PER TURN, and nothing alive between
//   turn 1          the row's ordinary launch: `args`, `task_delivery`, the
//                   task exactly as a one-shot dispatch delivers it
//   turn result     the row's own frozen `verdict` rule over that process's
//                   exit, and the handle read from THAT TURN's own stdout
//                   through `continuation_field`
//   turn N+1        the same launch with `resume_args` substituted from the
//                   handle turn N issued, and the caller's message delivered
//                   by `task_delivery`
//   close           nothing to close. `finish` commits the last successful turn
//
// Nothing above is new configuration. Every key it names is one a real row
// already declares for `resume`, which is the whole claim: a backend that can
// be resumed once can be resumed per turn, and cowork learns nothing about any
// product to do it.

/// The identifier the row selects.
let resumePerTurnDriver = "resume-per-turn"

/// The named ending a turn that issued no handle produces.
///
/// A NAME rather than a sentence, on the rule this repository keeps everywhere:
/// an agent branches on it without parsing English. It exists because the
/// alternative is the silent one — launching turn 2 with no handle would start
/// a FRESH worker that remembers nothing and answer the caller as though the
/// conversation had continued.
/// Spelled beside its sibling `session.turn-failed` rather than in the
/// `follow_up.no_continuation_handle` style: this is a DIAGNOSTIC on an ending,
/// and the diagnostics of this feature are kebab within their dot segment.
let noContinuationHandleEnding = "session.no-continuation-handle"

/// The refusal a row that selects this driver without the contract earns.
///
/// `resume_args` says how a handle goes back and `continuation_field` says
/// where it was read from. A row with neither has selected a driver it cannot
/// run, and the refusal comes before anything is launched — for an argv backend
/// the spawn IS the disclosure of the task, and no later refusal takes it back.
let driverNeedsContinuationRefusal = "cli.session-driver-needs-continuation"

// MARK: The worker

/// Workers as `/bin/sh` scripts, in `ContinuationWorkers`' own style and for its
/// own reason: `/usr/bin/python3`'s xcrun shim injects `SDKROOT` and `CPATH`
/// into a child, and a harness that changes the environment it is measuring
/// produced a false positive here once already.
enum ResumePerTurnWorkers {

    /// Every worker starts here: it SCANS its whole argument list for the
    /// handle rather than reading a fixed position, exactly as
    /// `ContinuationWorkers` does — the design never says where the resume
    /// arguments go in the argv, and a fixture that read `$3` would silently
    /// pin an ordering nobody decided.
    private static let findingTheHandle = """
    resumed=""
    previous=""
    for argument in "$@"; do
      case "$previous" in
        --resume) resumed="$argument" ;;
      esac
      previous="$argument"
    done
    """

    /// **The continuity proof.**
    ///
    /// On a fresh run it issues a handle and writes a NONCE to a file keyed by
    /// that handle — a value nothing else in the journey knows and nothing but
    /// this run could have written. On a resume it reads the nonce back through
    /// the handle it was given and prints it.
    ///
    /// That is what makes "did it actually continue" observable from outside.
    /// A second process launched with the handle prints the nonce; a fresh
    /// worker started over — the failure this whole driver exists to make
    /// impossible — prints `NO-CONTINUITY`, because it was never given a handle
    /// to look one up by.
    ///
    /// It echoes the handle back unchanged, which is what a backend that really
    /// resumed does, so turn 3 finds the same file turn 1 wrote.
    static func rememberingThroughItsHandle(nonceDirectory: String,
                                            nonce: String, handle: String) -> String {
        """
        \(findingTheHandle)
        mkdir -p '\(nonceDirectory)'
        if [ -n "$resumed" ]; then
          remembered=$(cat '\(nonceDirectory)'/"$resumed" 2>/dev/null)
          if [ -z "$remembered" ]; then remembered='NO-CONTINUITY'; fi
          printf '{"h":"%s","text":"REMEMBERED %s","asked":"%s"}\\n' \
            "$resumed" "$remembered" "$1"
          exit 0
        fi
        printf '%s' '\(nonce)' > '\(nonceDirectory)/\(handle)'
        printf '{"h":"%s","text":"OPENED","asked":"%s"}\\n' '\(handle)' "$1"
        exit 0
        """
    }

    /// Answers perfectly well and issues NO handle at all — exit zero, ordinary
    /// prose, nothing to compare.
    ///
    /// The sneakiest shape there is, and `ContinuationWorkers.losingTheHandle`
    /// names the same hazard one door along: the work succeeded and the
    /// conversation cannot be continued, and those are two different claims that
    /// must not be allowed to stand in for one another. Here it must end the
    /// session BY NAME rather than leaving a caller to reply into a worker that
    /// would start over.
    static func issuingNoHandle(saying what: String) -> String {
        """
        printf '{"text":"%s, and no handle anywhere in it"}\\n' '\(what)'
        exit 0
        """
    }

    /// Records every argument it was handed, then behaves like the remembering
    /// worker. A journey counts the launches to prove a refusal happened BEFORE
    /// one, and that a named ending started no second process.
    static func rememberingAndRecordingItsLaunches(
        to file: String, nonceDirectory: String, nonce: String, handle: String) -> String {
        """
        printf 'LAUNCH\\n' >> '\(file)'
        \(rememberingThroughItsHandle(nonceDirectory: nonceDirectory,
                                      nonce: nonce, handle: handle))
        """
    }

    /// Records its launches and issues no handle, so a journey can prove that a
    /// turn which produced nothing to continue with started no second process.
    static func recordingItsLaunchesAndIssuingNoHandle(to file: String,
                                                       saying what: String) -> String {
        """
        printf 'LAUNCH\\n' >> '\(file)'
        \(issuingNoHandle(saying: what))
        """
    }

    /// Opens the conversation briskly, and then makes every LATER turn a long
    /// one that writes down its own pid before it starts waiting.
    ///
    /// The pid is what makes containment checkable from outside. "The record
    /// says cancelled" is not the same claim as "no worker is still running" —
    /// a process cowork lost track of would satisfy the first and leave the
    /// user's directory being written to by something nothing can stop.
    static func openingThenLingering(recording pidFile: String,
                                     issuing handle: String, seconds: Int) -> String {
        """
        \(findingTheHandle)
        if [ -n "$resumed" ]; then
          trap 'exit 143' TERM
          printf '%s\\n' "$$" >> '\(pidFile)'
          printf '{"h":"%s","text":"A LONG TURN"}\\n' "$resumed"
          sleep \(seconds) &
          wait $!
          exit 0
        fi
        printf '{"h":"%s","text":"OPENED"}\\n' '\(handle)'
        exit 0
        """
    }

    /// Takes its turn and stays alive, so a journey can ask what happens to a
    /// reply while a turn is genuinely in flight.
    ///
    /// BOUNDED and trapped, on the rule `ContinuationWorkers.stillGoing` fixes:
    /// an unbounded busy-wait once left 163 orphans burning three cores.
    /// The same continuity proof, from a worker that **talks over its own
    /// handle** — announces it on line one and then floods, which is the
    /// ordinary shape of a real agent CLI and not an edge case.
    ///
    /// It exists because the retained transcript is a TAIL. A turn read through
    /// that tail loses a line-one handle the moment the worker says more than
    /// the bound, and the conversation then ends `session.no-continuation-handle`
    /// while the record beside it holds the handle, scanned as the bytes went
    /// past, present and proven. Measured on a real codex turn before this was
    /// pinned: `output-dropped-bytes: 6839`, and a two-turn conversation that
    /// could not reach turn 2.
    ///
    /// So the flood is the test. Without it every turn's handle sits inside the
    /// tail and nothing here can fail.
    static func rememberingWhileTalkingOverItsHandle(nonceDirectory: String,
                                                     nonce: String, handle: String,
                                                     floodLines: Int = 400) -> String {
        """
        \(findingTheHandle)
        mkdir -p '\(nonceDirectory)'
        if [ -n "$resumed" ]; then
          remembered=$(cat '\(nonceDirectory)'/"$resumed" 2>/dev/null)
          if [ -z "$remembered" ]; then remembered='NO-CONTINUITY'; fi
          printf '{"h":"%s","text":"REMEMBERED %s","asked":"%s"}\\n' \
            "$resumed" "$remembered" "$1"
          exit 0
        fi
        printf '%s' '\(nonce)' > '\(nonceDirectory)/\(handle)'
        printf '{"h":"%s","text":"OPENED","asked":"%s"}\\n' '\(handle)' "$1"
        index=0
        while [ $index -lt \(floodLines) ]; do
          printf '{"type":"noise","index":%s,"pad":"%s"}\\n' "$index" \
            'talking over the handle it already issued'
          index=$((index + 1))
        done
        exit 0
        """
    }

    /// The continuity proof, from a worker that also WRITES DOWN ITS ARGV.
    ///
    /// A conversation on a model-aware row has to carry the model and the effort
    /// into every turn, not only the first — a later turn quietly launched
    /// without them runs a different model, or thinks less hard, than the turn
    /// it continues, and answers just as fluently. Nothing downstream can tell.
    /// So each turn prints the arguments it was actually launched with, and the
    /// journey reads them back.
    static func rememberingAndReportingItsArgv(nonceDirectory: String,
                                                nonce: String, handle: String) -> String {
        """
        \(findingTheHandle)
        mkdir -p '\(nonceDirectory)'
        argv=""
        for argument in "$@"; do argv="$argv<$argument>"; done
        if [ -n "$resumed" ]; then
          remembered=$(cat '\(nonceDirectory)'/"$resumed" 2>/dev/null)
          if [ -z "$remembered" ]; then remembered='NO-CONTINUITY'; fi
          printf '{"h":"%s","text":"REMEMBERED %s","argv":"%s"}\\n' \
            "$resumed" "$remembered" "$argv"
          exit 0
        fi
        printf '%s' '\(nonce)' > '\(nonceDirectory)/\(handle)'
        printf '{"h":"%s","text":"OPENED","argv":"%s"}\\n' '\(handle)' "$argv"
        exit 0
        """
    }

    static func stillWorking(seconds: Int, issuing handle: String) -> String {
        """
        trap 'exit 143' TERM
        printf '{"h":"%s","text":"STILL WORKING"}\\n' '\(handle)'
        sleep \(seconds) &
        wait $!
        exit 0
        """
    }
}

// MARK: Staging a row that selects the driver

extension JourneyStage {

    /// A row that selects `resume-per-turn` and declares the continuation
    /// contract it runs on.
    ///
    /// Every key here is one a real CLI row already has for `resume`. That is
    /// the point of the driver and it is worth keeping visible in the fixture:
    /// nothing in this row is session grammar, and the session table carries
    /// only an identifier and — where a journey needs them — bounded numbers.
    func resumePerTurnBackend(
        _ name: String,
        running script: String,
        continuationField: String? = "h",
        resumeArgs: [String]? = ["--resume", "{resume}"],
        bounds: [String: Int] = [:],
        /// Further top-level keys, verbatim — `model_args`, `effort_args`.
        /// A row that takes a model at dispatch is the ordinary row now, and a
        /// conversation on one was refused until 2026-09-03.
        also extra: String = ""
    ) -> String {
        var row = """
        [cli.\(name)]
        executable = "/bin/sh"
        args = ["\(script)", "{task}"]
        task_delivery = "argv"

        """
        if !extra.isEmpty { row += extra.hasSuffix("\n") ? extra : extra + "\n" }
        if let continuationField {
            row += "continuation_field = \"\(continuationField)\"\n"
        }
        if let resumeArgs {
            row += "resume_args = [\(resumeArgs.map { "\"\($0)\"" }.joined(separator: ", "))]\n"
        }
        row += "\n  [cli.\(name).session]\n  driver = \"\(resumePerTurnDriver)\"\n"
        for key in bounds.keys.sorted() {
            row += "  \(key) = \(bounds[key]!)\n"
        }
        return row + "\n"
    }
}

// MARK: Reading the proof

/// The canary this slice writes into everything it dispatches.
func turnPayload(_ what: String) -> String { "TURN JOURNEY: \(what)" }

/// How many times a recording worker was launched.
///
/// A count and not a boolean, because the two claims this slice makes are about
/// counts: a refusal launches NOTHING, and a named ending launches no SECOND
/// process. "The file is absent" cannot say the second of those.
func launchesRecorded(in file: String) -> Int {
    guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { return 0 }
    return text.split(separator: "\n", omittingEmptySubsequences: true).count
}

/// Every pid a lingering worker wrote down. Empty when none ever started, which
/// is a perfectly good outcome for a turn contained before its spawn.
func pidsRecorded(in file: String) -> [pid_t] {
    guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { return [] }
    return text.split(separator: "\n", omittingEmptySubsequences: true).compactMap {
        pid_t($0.trimmingCharacters(in: .whitespaces))
    }
}

// Whether a pid is still there is asked with `stillRunning`, which the shared
// stage already owns (`JourneyStage.swift`). It asks the KERNEL rather than a
// record, which is the whole point of the question here: a record saying
// `cancelled` and a worker still writing to somebody's directory are two
// different facts, and only one of them is in the store.
