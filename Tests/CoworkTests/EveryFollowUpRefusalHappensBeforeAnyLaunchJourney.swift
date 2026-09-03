//: @use-case:dispatch.continuation.every_follow_up_refusal_happens_before_anything_launches
import Foundation
import Testing

/// The journey for
/// `dispatch.continuation.every_follow_up_refusal_happens_before_anything_launches`.
///
/// The seven refusals, and the claim that binds them: **every one happens
/// before anything is launched.**
///
/// ```
///   the predecessor is not terminal   a dispatch still running has no handle
///                                     to give
///   the predecessor is `blocked`      a worker that stopped because it could
///                                     not proceed is not a conversation to
///                                     continue          (ADR 016 clause 4)
///   no continuation handle recorded   the backend declared no mechanism, or
///                                     the run produced no handle
///   the backend is not visible now    a profile change is a decision somebody
///                                     made; it is not follow_up's to overrule
///   the fingerprint differs           the diff, unless acknowledged
///   the inherited workspace is gone   a continuation into a directory that no
///                                     longer validates is not the same work
///   an empty task                     the refusal every dispatch already makes
/// ```
///
/// Each case asserts three things, and the third is the one that needs a real
/// process: the refusal is named, no new dispatch appears in the root, and
/// **the predecessor's handle was never put in anybody's argv.** `list` coming
/// back empty would not prove the last one — a build that spawned the worker,
/// watched something fail and then refused would still have run the user's
/// agent, and for an argv backend the spawn IS the disclosure.
@Suite
struct EveryFollowUpRefusalHappensBeforeAnyLaunchJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private let subject = "refused before anything launches"
    private var handle: String { "R-NEVER-SENT-ANYWHERE" }
    private var argv: String { stage.path("argv-seen.txt") }

    /// The ordinary world: one row, one image, and a worker that writes down
    /// every argument it is handed.
    private func world(_ name: String = "agent") throws -> [String: String] {
        let image = try stage.continuationExecutable(
            "refusing",
            ContinuationWorkers.recordingItsArgv(to: argv, issuing: handle,
                                                 saying: followUpPayload(subject)))
        return try stage.configured(stage.continuingBackend(name, running: image))
    }

    /// The three assertions every case makes, in one place so no case can
    /// quietly make fewer.
    private func refused(_ reply: [String: Any], named token: String,
                         leaving before: [String], in environment: [String: String],
                         _ because: String) throws {
        #expect(reply.isError, "\(because): \(reply.text)")
        #expect(reply.text.contains(token),
                "refused BY NAME, so an agent can branch without parsing English: \(reply.text)")
        #expect(try dispatchIDsListed(in: environment).count == before.count,
                "a refusal admits no dispatch: \(reply.text)")
        #expect(!handleWasSent(handle, to: argv),
                """
                and nothing was launched with the predecessor's handle. For an argv backend \
                the spawn is the disclosure and no later refusal takes it back: \(reply.text)
                """)
    }

    @Test func `refuses a predecessor that has not finished, because it has no handle to give`()
        throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        // A worker that is still going. Bounded and trapped: this sleeps a
        // fixed few seconds and dies on TERM rather than spinning, because an
        // unbounded busy-wait once left 163 orphans burning three cores.
        let image = try stage.continuationExecutable(
            "slow", ContinuationWorkers.stillGoing(seconds: 6, saying: followUpPayload(subject)))
        let environment = try stage.configured(stage.continuingBackend("agent", running: image))

        let replies = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": followUpPayload("\(subject), still going"),
                          "backend": "agent", "workspace": NSNull()]) },
            // No `wait`, deliberately: the predecessor is RUNNING when the
            // follow-up is asked for, which is the whole of this case.
            { replies in .call(id: 3, "dispatch_resume",
                               ["intent": "a journey dispatch", "id": identifier(replies[2]),
                                "task": followUpPayload("\(subject), too early")]) },
        ], environment: environment).replies

        let refusal = try #require(replies[3])
        #expect(refusal.isError,
                "a dispatch still running has no handle to give: \(refusal.text)")
        #expect(refusal.text.contains(FollowUpRefusal.notTerminal),
                "and it says which of the seven this is: \(refusal.text)")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `refuses a predecessor that stopped blocked, which is not a conversation to continue`()
        throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        // It exits ZERO and declares `blocked`, so nothing but the declaration
        // can have produced the ending — and it issues a perfectly good handle
        // on the way out, so the refusal cannot be the handle being missing.
        let image = try stage.continuationExecutable(
            "stuck", ContinuationWorkers.blocked(issuing: handle,
                                                 saying: followUpPayload("\(subject), no grant")))
        let environment = try stage.configured(stage.continuingBackend("agent", running: image))
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), blocked"),
                                             backend: "agent", in: environment)
        #expect(fact("state", in: first.status) == "blocked",
                "the predecessor really did end blocked: \(first.status)")

        let before = try dispatchIDsListed(in: environment)
        let refused = try followedUp(first.id, task: followUpPayload("\(subject), continue"),
                                     in: environment)
        try self.refused(refused.reply, named: FollowUpRefusal.blocked, leaving: before,
                         in: environment,
                         "what must change is the grant, not the next thing said to the worker")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `refuses a predecessor whose run produced no handle at all`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let image = try stage.continuationExecutable(
            "silent", ContinuationWorkers.issuingNothing(saying: followUpPayload(subject)))
        let environment = try stage.configured(stage.continuingBackend("agent", running: image))
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), no handle"),
                                             backend: "agent", in: environment)
        let before = try dispatchIDsListed(in: environment)

        let refused = try followedUp(first.id, task: followUpPayload("\(subject), continue"),
                                     in: environment)
        try self.refused(refused.reply, named: FollowUpRefusal.noHandle, leaving: before,
                         in: environment,
                         "there is nothing to send back, and a guess is not a handle")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `refuses a backend this configuration no longer makes visible`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let yesterday = try world("retiring")
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), old backend"),
                                             backend: "retiring", in: yesterday)

        // Today's configuration names a different row entirely. The record is
        // ordinary history and `list` still finds it; what cannot happen is a
        // LAUNCH against a backend nobody is offering.
        let today = try world("current")
        let before = try dispatchIDsListed(in: today)
        let refused = try followedUp(first.id, task: followUpPayload("\(subject), continue"),
                                     in: today)
        try self.refused(refused.reply, named: FollowUpRefusal.backendNotVisible, leaving: before,
                         in: today,
                         "a profile change is a decision somebody made; follow_up does not overrule it")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `refuses an inherited workspace that no longer validates`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try world()
        let place = stage.path("workspace-that-goes")
        try FileManager.default.createDirectory(atPath: place, withIntermediateDirectories: true)

        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), in a place"),
                                             backend: "agent", workspace: place,
                                             in: environment)
        #expect(fact("workspace", in: first.status) == place,
                "the predecessor really did run there: \(first.status)")
        try FileManager.default.removeItem(atPath: place)
        let before = try dispatchIDsListed(in: environment)

        let refused = try followedUp(first.id, task: followUpPayload("\(subject), continue"),
                                     in: environment)
        try self.refused(refused.reply, named: FollowUpRefusal.workspaceGone, leaving: before,
                         in: environment,
                         """
                         a continuation into a directory that no longer validates is not the \
                         same work, and inheriting is not the same as improvising
                         """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `refuses an empty task by the same name every dispatch already refuses it`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try world()
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), fine"),
                                             backend: "agent", in: environment)
        let before = try dispatchIDsListed(in: environment)

        let refused = try followedUp(first.id, task: "", in: environment)
        try self.refused(refused.reply, named: FollowUpRefusal.emptyTask, leaving: before,
                         in: environment,
                         """
                         the task is the caller's new one and there has to BE one — and it is \
                         the refusal dispatch already makes, not a second spelling of it
                         """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `refuses a moved fingerprint without ever putting the handle in an argv`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let before = try stage.configured(stage.continuingBackend(
            "agent",
            running: try stage.continuationExecutable(
                "moving", ContinuationWorkers.recordingItsArgv(
                    to: argv, issuing: handle, saying: followUpPayload("\(subject), shape one")))))
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), before"),
                                             backend: "agent", in: before)
        let listed = try dispatchIDsListed(in: before)

        // The same path, different bytes. Everything the caller can see about
        // the row is unchanged.
        let after = try stage.configured(stage.continuingBackend(
            "agent",
            running: try stage.continuationExecutable(
                "moving", ContinuationWorkers.recordingItsArgv(
                    to: argv, issuing: handle, saying: followUpPayload("\(subject), shape two")))))
        let refused = try followedUp(first.id, task: followUpPayload("\(subject), continue"),
                                     in: after)
        try self.refused(refused.reply, named: FollowUpRefusal.backendChanged, leaving: listed,
                         in: after,
                         """
                         a handle that would be sent to the wrong backend must never be sent at \
                         all — which is why the fingerprint is checked before launch and not after
                         """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
}
//: @use-case:end dispatch.continuation.every_follow_up_refusal_happens_before_anything_launches
