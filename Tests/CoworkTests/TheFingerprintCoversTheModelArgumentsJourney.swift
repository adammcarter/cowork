//: @use-case:dispatch.model.the_fingerprint_covers_the_model_arguments
import Foundation
import Testing

/// The journey for `dispatch.model.the_fingerprint_covers_the_model_arguments`.
///
/// **The eighth field, and it was missed because it did not exist yet.** Round 4
/// of the follow-up design closed exactly this hole for base `args` and `env`:
///
/// > a row can keep its executable, credential, `resume_args` and
/// > `continuation_field` identical and change base `args` or `env` so that the
/// > same binary resumes under one and merely echoes the handle back under
/// > another — `MODE=resume` versus `MODE=echo`. Cowork would have reported an
/// > exact match and then trusted a witness the new shape never earned.
///
/// and stated the principle it was reasoning from: **command shape is
/// evidentiary, so command shape is fingerprinted.** `model_args` is command
/// shape. It is a declared argument array that lands in the argv of every
/// dispatch against the row, and it did not exist when that round ran.
///
/// ```
///   BEFORE the follow-up          AFTER it
///   ────────────────────          ────────
///   model_args =                  model_args =
///     ["-m", "opencode/{model}"]    ["--model", "{model}"]
///
///   record says: big-pickle       record still says: big-pickle
///   worker was handed:            worker would be handed:
///     -m opencode/big-pickle        --model big-pickle
/// ```
///
/// The recorded model is the same model; the command it reaches the worker in is
/// a different command, against a shape nobody compared. `follow_up` must refuse
/// it as `follow_up.backend_changed` and NAME `model_args`, exactly as it does
/// for the seven fields already covered — a diff that said only "something
/// changed" sends the caller looking for it themselves.
///
/// Everything outside `model_args` is byte-identical at both ends: the same
/// `/bin/sh`, the same script path inside the same `args`, the same
/// `task_delivery`, the same `continuation_field` and `resume_args`, no `env`.
/// So a refusal here is attributable to that field and to nothing else.
@Suite
struct TheFingerprintCoversTheModelArgumentsJourney {
    private let stage: JourneyStage
    /// Created once and named by both shapes, so `args` is byte-identical
    /// across the change and the executable digest cannot be what moved.
    private let script: String

    init() throws {
        let stage = try JourneyStage()
        self.stage = stage
        script = try stage.script(
            "harness",
            ContinuationWorkers.echoing(Self.handle, saying: followUpPayload(Self.subject)))
    }

    private static let subject = "the fingerprint covers model_args"
    private static let handle = "F-ISSUED-UNDER-THE-OLD-FLAG"

    /// One model-aware row, in whichever `model_args` spelling is asked for.
    private func row(modelArgs: String) -> String {
        """
        [cli.harness]
        executable = "/bin/sh"
        args = ["\(script)", "{task}"]
        task_delivery = "argv"
        model_args = \(modelArgs)
        continuation_field = "session_id"
        resume_args = ["--resume", "{resume}"]

        """
    }

    @Test func `refuses a follow_up when model_args has moved`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")

        let before = try stage.configured(row(modelArgs: #"["-m", "opencode/{model}"]"#))
        let first = try dispatchedAndSettled(
            task: followUpPayload("\(Self.subject), issued under -m"),
            backend: "harness/big-pickle", in: before)
        #expect(!first.id.isEmpty,
                "the predecessor was never recorded, so there is nothing to follow")

        let after = try stage.configured(row(modelArgs: #"["--model", "{model}"]"#))
        let refusal = try followedUp(
            first.id, task: followUpPayload("\(Self.subject), across model_args"), in: after).reply

        #expect(refusal.isError, """
            exact match or refusal. `model_args` decides what the process IS — the recorded \
            model is the same model and the command it reaches the worker in is a different \
            command — so a handle issued before it moved must not be sent after: \(refusal.text)
            """)
        #expect(refusal.text.contains(FollowUpRefusal.backendChanged),
                "refused by the name a caller can branch on: \(refusal.text)")
        #expect(refusal.text.contains("model_args"), """
            and the refusal NAMES the field that moved. Command shape is evidentiary, so a diff \
            that omits the one array this row's model travels in tells the caller nothing they \
            can put to their user: \(refusal.text)
            """)
        let moved = fingerprints(in: refusal.text)
        #expect(!moved.predecessor.isEmpty && moved.predecessor != moved.current, """
            the two fingerprints are equal, which is the defect itself: the canonical form omits \
            `model_args`, so both shapes digest alike and an exact match is reported for a row \
            that changed the flag its model rides on: \(refusal.text)
            """)

        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
}
//: @use-case:end dispatch.model.the_fingerprint_covers_the_model_arguments
