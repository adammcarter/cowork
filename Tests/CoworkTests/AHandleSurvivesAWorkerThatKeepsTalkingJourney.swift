//: @use-case:dispatch.continuation.a_handle_survives_a_worker_that_keeps_talking
import Foundation
import Testing

/// The journeys for
/// `dispatch.continuation.a_handle_survives_a_worker_that_keeps_talking` and
/// `dispatch.continuation.a_resume_carries_the_label_its_caller_gave_it`.
///
/// **The defect, in the shape it was measured in.** A handle used to be read
/// only after a run, out of the retained transcript — a two-thousand byte tail
/// of a bounded ring. A backend that publishes its handle ONCE, on its first
/// line, and then narrates for four megabytes therefore left nothing to read:
/// on 2026-09-02, none of 187 codex-family dispatch records on the user's own
/// disk had ever captured one, and every `resume` against them was refused for
/// a conversation the worker had genuinely left open.
///
/// So the worker here is that worker. It announces its handle on line one and
/// then says several times the whole retention bound in progress frames, and it
/// does so on BOTH runs — the handle that comes BACK has to survive the same
/// window as the one that went out, or the witness is being read out of a
/// transcript rather than out of the run.
///
/// ```
///   raw                    a row that reads its answer byte for byte
///   stream_json_result     the same stream with NO result frame in it, which
///                          is exactly the codex case: the extractor finds
///                          nothing to lift, the transcript stays raw, and the
///                          handle has to have been captured or it is gone
/// ```
///
/// The second row rides here rather than in a suite of its own because it is
/// the same call: a `resume` that was given a label kept dropping it between
/// the validator that admitted it and the record that was written, so three
/// dispatches on the user's disk are sealed `intent: null` with a label their
/// caller supplied. The status of the very dispatch this journey resumes is
/// where that shows.
@Suite
struct AHandleSurvivesAWorkerThatKeepsTalkingJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// NOT `session_id`. The field is whatever the row named, and naming the
    /// one spelling that already worked would let a build that recognised a
    /// single agent's frames pass this journey.
    private static let field = "thread_id"
    private static let handle = "H-PRINTED-THEN-BURIED"
    private static let subject = "a handle printed before a wall of progress"

    /// A ring of four kibibytes, so a worker can outrun it in a moment.
    ///
    /// A configured bound and not a test seam: `live_bytes_per_source` is a
    /// shipped key, and the journey is measuring the product under a retention
    /// policy somebody could write.
    private static let retention = """
    [retention]
    live_bytes_per_source = 4096
    live_bytes_total = 1048576
    sealed_bytes_total = 67108864

    """

    /// One line of narration, and there are four hundred of them: about thirty
    /// kibibytes, which is seven times the ring and fifteen times the tail the
    /// transcript keeps.
    private static let narration =
        #"{"type":"item.completed","text":"NARRATION-THAT-BURIES-THE-HANDLE"}"#

    /// The worker: it publishes its handle FIRST and then talks over it.
    ///
    /// On a resume it publishes the handle it was HANDED — a backend that
    /// really continued behaves this way — so the witness is decided by whether
    /// cowork could read that line back, and by nothing else.
    ///
    /// It scans its whole argument list for the handle rather than reading a
    /// fixed position: the design never says where the resume arguments go in
    /// the argv, and a fixture that read `$3` would pin an ordering nobody
    /// decided.
    private func worker(_ name: String) throws -> String {
        try stage.script(name, """
        resumed=""
        previous=""
        for argument in "$@"; do
          case "$previous" in
            --resume) resumed="$argument" ;;
          esac
          previous="$argument"
        done
        if [ -n "$resumed" ]; then
          printf '{"type":"thread.started","\(Self.field)":"%s"}\\n' "$resumed"
        else
          printf '{"type":"thread.started","\(Self.field)":"%s"}\\n' '\(Self.handle)'
        fi
        i=0
        while [ $i -lt 400 ]; do
          printf '%s\\n' '\(Self.narration)'
          i=$((i+1))
        done
        exit 0
        """)
    }

    /// A row declaring both halves of the continuation contract, under a
    /// retention policy its worker will exceed several times over.
    private func world(_ name: String, output: String?) throws -> [String: String] {
        var row = """
        [cli.\(name)]
        executable = "/bin/sh"
        args = ["\(try worker(name))", "{task}"]
        task_delivery = "argv"
        continuation_field = "\(Self.field)"
        resume_args = ["--resume", "{resume}"]

        """
        if let output {
            row += """
            output = "\(output)"
            verdict = "exit_code"

            """
        }
        return try stage.configured(row + "\n" + Self.retention)
    }

    /// The two answer shapes a row can declare, both of which have to keep the
    /// handle. Parameterised rather than copied, because the difference between
    /// them is one configuration key and a near-duplicate suite would drift.
    struct Arm: Sendable, CustomTestStringConvertible {
        let name: String
        /// `nil` is the standing `raw`, written as absence because that is how
        /// a row that says nothing about its answer is configured.
        let output: String?

        var testDescription: String { output ?? "raw" }
    }

    static let arms = [
        Arm(name: "talkative-raw", output: nil),
        // The codex case exactly: the extractor is configured, the stream
        // carries no `type: "result"` frame for it to lift, and the ending is
        // judged by the exit status. Nothing synthesises a handle line into the
        // retained transcript on this path, so the capture is the only witness.
        Arm(name: "talkative-stream", output: "stream_json_result"),
    ]

    private func predecessorThenResume(_ arm: Arm) throws
        -> (predecessor: String, resumed: String, reply: [String: Any]) {
        let environment = try world(arm.name, output: arm.output)
        let first = try dispatchedAndSettled(
            task: followUpPayload("\(Self.subject), first"),
            backend: arm.name, in: environment)
        let next = try followedUp(first.id,
                                  task: followUpPayload("\(Self.subject), continue"),
                                  in: environment)
        return (first.status, next.status, next.reply)
    }

    @Test(arguments: arms)
    func `keeps a handle the worker buried under its own progress`(_ arm: Arm) throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let run = try predecessorThenResume(arm)

        // THE MEASUREMENT FIRST. If the transcript still held the handle this
        // journey would prove nothing at all — the old build passed that way.
        #expect(!spokenOnStdout(run.predecessor).contains(Self.handle), """
        the retained transcript still holds the handle, so this journey is not measuring the \
        capture at all. The worker must outrun the retention bound: \(run.predecessor)
        """)
        #expect(fact(Continuation.issued, in: run.predecessor) == Continuation.present, """
        the predecessor issued a handle and cowork has it — read off the bytes as they went \
        past, because there is nowhere else left to read it from: \(run.predecessor)
        """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test(arguments: arms)
    func `resumes the conversation the buried handle names`(_ arm: Arm) throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let run = try predecessorThenResume(arm)

        #expect(!run.reply.isError, """
        the resume was admitted. A refused one is the defect itself — `no_continuation_handle` \
        for a conversation the worker really did leave open: \(run.reply.text)
        """)
        #expect(fact(Continuation.verdict, in: run.resumed) == Continuation.continued, """
        the handle that came back is the handle that went out, and BOTH had to survive the \
        same bounded window to say so: \(run.resumed)
        """)
        #expect(fact(Continuation.returned, in: run.resumed) == Continuation.present,
                "something came back: \(run.resumed)")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test(arguments: arms)
    func `never renders the handle it is holding`(_ arm: Arm) throws {
        // A handle is a CAPABILITY — whoever holds the bytes can resume that
        // conversation against the user's own agent — and ADR 003 clause 8 and
        // ADR 016 clause 2 both say `status` never returns one. Capturing it
        // into the record put it somewhere new, so the rule is asked again
        // where the new thing is.
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let run = try predecessorThenResume(arm)

        // The whole rendering, not one block: the worker's own transcript is
        // four hundred lines of narration by here, so these bytes appearing
        // anywhere in the reply can only be cowork having put them there.
        #expect(!run.predecessor.contains(Self.handle), """
        cowork rendered the handle it captured. The field says a handle EXISTS and stops: \
        \(run.predecessor)
        """)
        #expect(!run.resumed.contains(Self.handle),
                "and the resume's own reply does not carry it either: \(run.resumed)")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

//: @use-case:end dispatch.continuation.a_handle_survives_a_worker_that_keeps_talking

    // MARK: What the resumed dispatch says it is for

//: @use-case:dispatch.continuation.a_resume_carries_the_label_its_caller_gave_it
    @Test(arguments: arms)
    func `says what the resumed work is for, in the words its caller chose`(_ arm: Arm) throws {
        // MEASURED, and the reason this row exists: `resume` validated the
        // label its caller sent and then never passed it on, so every dispatch
        // it minted was sealed `intent: null` — `d_FC352F2B`, `d_473953A0` and
        // `d_241FDD17` on the user's own disk, one of which is the
        // compatibility fixture in the unit suite. A panel showing that work had
        // nothing to call it by.
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let run = try predecessorThenResume(arm)

        #expect(fact("intent-display", in: run.resumed) == "a journey resume", """
        the resumed dispatch reports the label its caller supplied. `none supplied` is the \
        defect: the argument was admitted, refused for being blank or oversized, and then \
        dropped on the way to the record: \(run.resumed)
        """)
        #expect(fact("intent-display", in: run.predecessor) == "a journey dispatch", """
        and the predecessor keeps its OWN label. A resume never inherits one — the \
        predecessor's title names the predecessor's work: \(run.predecessor)
        """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
//: @use-case:end dispatch.continuation.a_resume_carries_the_label_its_caller_gave_it
}
