//: @use-case:dispatch.continuation.the_fingerprint_covers_the_whole_effective_invocation
import Foundation
import Testing

/// The journey for
/// `dispatch.continuation.the_fingerprint_covers_the_whole_effective_invocation`.
///
/// **Rounds 1, 2 and 4, which each found one more thing missing from it.** A
/// handle is an opaque string and means nothing without the thing that issued
/// it, so cowork records that thing's identity with the dispatch and compares it
/// at follow-up. What counts as "that thing" is the part that took three rounds:
///
/// ```
///   executable identity     the resolved path AND A DIGEST OF ITS CONTENT.
///                           Metadata is not identity — device, inode, size and
///                           mtime can all be restored after a rewrite, and
///                           mtime is settable by anyone            (round 2)
///   continuation contract   BOTH keys: `resume_args` (how the handle goes
///                           back) and `continuation_field` (where it was read
///                           from). Only the first was here, so a build could
///                           change where it reads the handle and still report
///                           an exact match                          (round 1)
///   effective invocation    base `args`, `task_delivery`, the configured
///                           `env`, `workspace_args`. A row can keep everything
///                           above identical and change `MODE=resume` to
///                           `MODE=echo`                             (round 4)
/// ```
///
/// **Exact match or refusal.** No "close enough", no precedence, no field
/// cowork decides is cosmetic. A Homebrew upgrade that moves the executable and
/// a credential swap that means a different account are indistinguishable to
/// cowork, and it says so rather than choosing.
///
/// Parameterised because the rule is the same rule seven times and the failure
/// mode is always one field going unwatched. Every case moves EXACTLY ONE
/// thing; everything else in the row is byte-identical across the two shapes.
@Suite
struct TheFingerprintCoversTheEffectiveInvocationJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private let subject = "the fingerprint covers the effective invocation"
    private var handle: String { "F-ISSUED-BEFORE-THE-MOVE" }

    /// One field of the invocation, and the two shapes either side of moving
    /// it. The `field` is the word the refusal must name, because a diff that
    /// says only "something changed" sends the caller looking.
    enum Field: String, CaseIterable, Sendable {
        case executable
        case args
        case taskDelivery = "task_delivery"
        case environment = "env"
        case workspaceArgs = "workspace_args"
        case resumeArgs = "resume_args"
        case continuationField = "continuation_field"
    }

    /// The row for one shape. `moved` is false for the shape that issued the
    /// handle and true for the one that would run now — and outside the field
    /// under test the two are identical, which is what makes a refusal here
    /// attributable to that field alone.
    private func row(_ field: Field, moved: Bool) throws -> String {
        // The image's CONTENT is what the digest sees, so the executable case
        // rewrites the same path with a different body. Every other case gets
        // byte-identical bodies at both ends.
        let body = ContinuationWorkers.echoing(
            handle,
            saying: followUpPayload(
                "\(subject), \(field.rawValue)"
                    + (field == .executable && moved ? ", rebuilt in place" : "")))
        let image = try stage.continuationExecutable("fingerprinted", body)
        return stage.continuingBackend(
            "agent", running: image,
            continuationField: field == .continuationField && moved
                ? "conversation_id" : "session_id",
            resumeArgs: field == .resumeArgs && moved
                ? ["-r", "{resume}"] : ["--resume", "{resume}"],
            arguments: field == .args && moved
                ? ["--quiet", "{task}"] : ["{task}"],
            taskDelivery: field == .taskDelivery && moved ? "stdin_raw" : "argv",
            workspaceArgs: field == .workspaceArgs && moved
                ? ["--chdir", "{workspace}"] : ["--cwd", "{workspace}"],
            environment: ["FOLLOW_UP_MODE": field == .environment && moved ? "echo" : "resume"])
    }

    /// A predecessor issued under the shape before the move, then a follow-up
    /// asked under the shape after it.
    private func across(_ field: Field) throws -> (predecessor: String, refusal: [String: Any]) {
        let before = try stage.configured(try row(field, moved: false))
        let first = try dispatchedAndSettled(
            task: followUpPayload("\(subject), issued before moving \(field.rawValue)"),
            backend: "agent", in: before)
        let after = try stage.configured(try row(field, moved: true))
        let refused = try followedUp(
            first.id, task: followUpPayload("\(subject), across \(field.rawValue)"), in: after)
        return (first.id, refused.reply)
    }

    @Test(arguments: Field.allCases)
    func `refuses a follow_up when any one field of the invocation has moved`(field: Field) throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let attempt = try across(field)

        #expect(attempt.refusal.isError,
                """
                exact match or refusal. \(field.rawValue) decides what the process IS, so a \
                handle issued before it moved must not be sent after: \(attempt.refusal.text)
                """)
        #expect(attempt.refusal.text.contains(FollowUpRefusal.backendChanged),
                "refused by the name a caller can branch on: \(attempt.refusal.text)")
        #expect(attempt.refusal.text.contains(field.rawValue),
                """
                and the refusal NAMES the field that moved. A diff that said only "something \
                changed" would send the caller looking for it themselves, which is the \
                opposite of a question they can put to their user: \(attempt.refusal.text)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `treats the same path with different bytes as a different executable`() throws {
        // Round 2's finding, stated on its own because it is the one people
        // argue about: nothing MOVED. The path is the same path, the row is
        // untouched, and only the bytes behind it changed — which is exactly
        // what an in-place upgrade does.
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let attempt = try across(.executable)

        #expect(attempt.refusal.text.contains(FollowUpRefusal.backendChanged),
                """
                content is the only thing that answers "the same executable" — an in-place \
                upgrade at an unchanged path is a different issuer: \(attempt.refusal.text)
                """)
        let moved = fingerprints(in: attempt.refusal.text)
        #expect(!moved.predecessor.isEmpty && moved.predecessor != moved.current,
                """
                and the two fingerprints differ, which is the only place the change is \
                visible: the path, the row and every flag on it are identical: \
                \(attempt.refusal.text)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `admits a follow_up when nothing in the invocation moved at all`() throws {
        // The control, and it earns its place: without it every assertion above
        // is satisfied by a build that refuses every follow-up there is.
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let unchanged = try stage.configured(try row(.args, moved: false))
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), control"),
                                             backend: "agent", in: unchanged)
        let next = try followedUp(first.id, task: followUpPayload("\(subject), control continue"),
                                  in: unchanged)

        #expect(!next.reply.isError,
                """
                an unchanged row is an exact match and the follow-up proceeds. A build that \
                refused here would refuse everything, and every case above would pass while \
                the tool did nothing: \(next.reply.text)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
}
//: @use-case:end dispatch.continuation.the_fingerprint_covers_the_whole_effective_invocation
