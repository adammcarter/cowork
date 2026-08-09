//: @use-case:dispatch.model.an_acknowledged_change_cannot_drop_the_model
// `@testable` to measure a fingerprint the way a dispatch does and to mint the
// identifiers a planted record is filed under — both internal on purpose.
@testable import CoworkKit
import Foundation
import Testing

/// An acknowledged backend change buys a LAUNCH, and it does not buy the model
/// being dropped on the way to it.
///
/// **This is a live defect, read off the source rather than imagined.**
/// `descriptor.takesModel` is consulted in four places and not one of them is in
/// `follow_up`. `Dispatcher.swift:1019` already guards `carriesContinuation`
/// AFTER acknowledgement, and its comment says exactly why — "an acknowledged
/// change can leave a row that no longer declares the mechanism at all". The
/// identical guard for `takesModel` was never written, so:
///
/// ```
///   record: route .modelCLI(row: "zen", model: "big-pickle")
///   user removes model_args from [cli.zen]
///   follow_up            →  refused backendChanged, hands back a transition ✔
///   caller acknowledges, as the refusal invites
///   Invocation:112       →  `if let model, !descriptor.modelArguments.isEmpty`
///                           is FALSE. The model is dropped.
///   the row runs whatever it was baked with, and the reply reads normal
/// ```
///
/// That is refusal 2's failure mode in the design's own words: "a build that
/// dropped it would run whatever the row was baked with and answer as though the
/// caller's model had been honoured." The mirror is the same failure the other
/// way up — an `.exactCLI` record whose row LATER GAINS `model_args` launches
/// with `model == nil`, the whole array skipped, in a command a fresh dispatch
/// would refuse with `modelRequired`.
///
/// **WHICH ANSWER THIS SUITE ASKS FOR: refuse. Both arms. Stated here because it
/// is a design decision and not an implementation detail.**
///
/// ```
///   arm A  the row LOST model_args        there is nowhere to put the model
///          ├─ launch with it honoured  ✘  there is no argument array to put it in
///          ├─ launch without it        ✘  the run is baked-in, reported as the
///          │                              caller's — refusal 2, exactly
///          └─ REFUSE                   ✔  and by the name that says a MODEL is
///                                         what has nowhere to go
///
///   arm B  the row GAINED model_args      there is no model to honour
///          ├─ launch with it honoured  ✘  the record's route is exactCLI: its
///          │                              model is nil, and inventing one from
///          │                              the slash in a stored name is the
///          │                              re-splitting DispatchRoute exists to stop
///          ├─ launch without it        ✘  the token reaches the worker verbatim —
///          │                              the measured bug refusal 1 is FOR
///          └─ REFUSE                   ✔  as a fresh dispatch to that row already is
/// ```
///
/// So "launch with the model honoured" is not available on either arm: one has
/// nowhere to put a model and the other has no model to put. An acknowledgement
/// says the caller approved a MOVE; nobody authorised cowork to answer as though
/// a model it never passed had been honoured, and nobody can.
///
/// The refusal's exact wording is deliberately not pinned. What is pinned is
/// that NOTHING SPAWNS, that it is the caller's to correct rather than a fault,
/// and that the answer names the model as the thing that is wrong — a follow-up
/// refused for a reason about handles would send somebody to the wrong half of
/// their row.
@Suite
struct AnAcknowledgedChangeCannotDropTheModelTests {

    private let root: URL
    private let store: FileSystemDispatchRecords
    private let registry: Registry
    private let control = RecordingProcessControl()
    private let events = RecordingProcessEventSource()

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("acknowledged-model-\(UUID().uuidString)")
        store = try FileSystemDispatchRecords(root: root)
        registry = Registry(records: store, owner: Epoch.minted())
    }

    private func configured(_ toml: String) throws -> Configuration {
        do {
            return try Configuration.read(source: toml)
        } catch {
            Issue.record("""
                the configuration under test did not load, so there was nothing to follow up \
                against: \(error). `model_args` is the key this whole slice adds.
                """)
            throw error
        }
    }

    private func dispatcher(_ configuration: Configuration) -> Dispatcher {
        Dispatcher(configuration: configuration, registry: registry, control: control,
                   events: { [events] in events }, workspaces: WorkspacesStub())
    }

    private func endEveryWorker(_ ids: [DispatchID]) async {
        for identifier in control.spawnedIdentifiers {
            control.markExited(identifier, status: 0)
        }
        events.release()
        for id in ids { _ = await registry.wait(id, for: .seconds(5)) }
    }

    // MARK: The rows, before and after somebody edits their file

    /// The model-aware row as it stood when the dispatch ran: both halves of the
    /// continuation contract, and a model that rides behind a fixed prefix.
    private static let modelAwareRow = """
    [cli.zen]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"
    model_args = ["-m", "opencode/{model}"]
    continuation_field = "session_id"
    resume_args = ["--resume", "{resume}"]
    """

    /// The SAME row after the user deleted `model_args` and nothing else. Every
    /// other fingerprinted field is byte-identical, so the diff a refusal hands
    /// back names one field and the acknowledgement approves one change.
    private static let rowThatLostItsModel = """
    [cli.zen]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"
    continuation_field = "session_id"
    resume_args = ["--resume", "{resume}"]
    """

    /// A plain exact row, with the continuation contract and no model mechanism.
    private static let exactRow = """
    [cli.solo]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"
    continuation_field = "session_id"
    resume_args = ["--resume", "{resume}"]
    """

    /// The same row after the user gave it `model_args`, which is what somebody
    /// collapsing seven rows into one does on the way past.
    private static let exactRowThatGainedAModel = """
    [cli.solo]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"
    model_args = ["-m", "opencode/{model}"]
    continuation_field = "session_id"
    resume_args = ["--resume", "{resume}"]
    """

    /// A row that has to exist under every configuration, so a refusal always
    /// has something to offer and no arm can read the same way by accident.
    private static let bystanderRow = """
    [cli.helper]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"
    """

    // MARK: A finished dispatch to follow up

    /// A settled CLI dispatch that really issued a handle, filed under the route
    /// it really took.
    private func plant(named name: String, route: DispatchRoute,
                       running descriptor: Descriptor,
                       issuing handle: String) async throws -> DispatchID {
        let id = DispatchID()
        let evidence = ContinuationEvidence(
            fingerprint: ContinuationFingerprint.measuring(
                name, descriptor, committing: await registry.continuationCommitment()))
        _ = try store.write(DispatchRecord(id: id, backend: name, task: "the earlier work",
                                           workspace: nil, continuation: evidence, route: route))
        // Handed over before it is settled: `queued` cannot reach `succeeded`,
        // because success means a worker ran and none did (ADR 018 clause 1).
        _ = try store.start(id)
        _ = try store.settle(
            id, as: Verdict(state: .succeeded, strength: .exitCodeOnly),
            with: RetainedOutput(standardOutput: Transcript(
                text: #"{"session_id":"\#(handle)","text":"done"}"#)))
        return id
    }

    /// The transition a refusal NAMES, or `nil` for a refusal that named none.
    ///
    /// A plain function over one value, so the tests below read it the way
    /// every other suite reads a refusal: ask, then require.
    private static func transition(named failure: Dispatcher.Failure) -> ContinuationTransition? {
        guard case let .refused(.backendChanged(predecessor, was, now, _)) = failure else {
            return nil
        }
        return ContinuationTransition(predecessor: predecessor, predecessorFingerprint: was,
                                      currentFingerprint: now)
    }

    /// The transition this follow-up is refused with, which is the one a caller
    /// takes to their user and comes back naming. Read OFF the refusal rather
    /// than computed here: a test that built its own would pass against a build
    /// whose refusal named a different pair.
    private func transitionRefusing(_ predecessor: DispatchID,
                                    under configuration: Configuration) async throws
        -> ContinuationTransition {
        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(configuration).followUp(predecessor.value, task: "continue")
        }
        let refusal = try #require(failure, """
            the follow-up was not refused at all, so there is no transition to acknowledge and \
            the change went through unremarked
            """)
        return try #require(Self.transition(named: refusal), """
            the row moved and the follow-up came back as \(refusal.message) rather than as a \
            fingerprint diff. Every arm below is about what an ACKNOWLEDGEMENT of that diff may \
            buy, so there is nothing here to acknowledge
            """)
    }

    // MARK: Arm A — the row lost the mechanism the record's model needs

    @Test func `refuses an acknowledged follow up whose row no longer takes a model`() async
        throws
    {
        // THE LIVE DEFECT. The record's route says `zen/big-pickle` ran with the
        // model `big-pickle`; today's `[cli.zen]` declares no `model_args`, so
        // there is nowhere to put it. `Invocation.building` skips the array
        // whole, the row runs whatever it was baked with, and the reply reads
        // exactly like one that honoured the caller's model.
        let before = try configured(Self.modelAwareRow + "\n" + Self.bystanderRow)
        let after = try configured(Self.rowThatLostItsModel + "\n" + Self.bystanderRow)
        let predecessor = try await plant(
            named: "zen/big-pickle", route: .modelCLI(row: "zen", model: "big-pickle"),
            running: try #require(before.backends["zen"]), issuing: "H-ACK-A")
        let acknowledgement = try await transitionRefusing(predecessor, under: after)

        do {
            let id = try await dispatcher(after).followUp(predecessor.value, task: "continue",
                                                          acknowledging: acknowledgement)
            Issue.record("""
                an acknowledged follow-up LAUNCHED against a row that no longer takes a model. \
                The caller approved a move; nobody approved their model being dropped, and the \
                worker that just started is running whatever `[cli.zen]` was baked with while the \
                record still says the dispatch ran `big-pickle`. Argv: \
                \(control.spawns.map(\.invocation.arguments))
                """)
            await endEveryWorker([id])
        } catch {
            // Plain `catch`, for the reason recorded on the sibling arm below:
            // `followUp` throws typed, so `catch … as Dispatcher.Failure` is a
            // redundant cast that crashed the SIL ownership verifier in this
            // toolchain and stopped the entire target building.
            #expect(error.kind == "refused", """
                a row the user edited is the caller's to correct, not cowork failing at its own \
                job: \(error.message)
                """)
            #expect(error.message.lowercased().contains("model"), """
                the follow-up was refused and never says that the MODEL is what has nowhere to \
                go, so the row's author is sent to look at the wrong half of their own row: \
                \(error.message)
                """)
            #expect(error.message.contains("zen"), """
                and it does not name the row or the backend the record kept: \(error.message)
                """)
            #expect(!error.message.contains("follow_up.no_continuation_handle"), """
                refused as a missing HANDLE, which is the guard sitting one line away and a \
                statement about the wrong mechanism entirely — the handle is right there in the \
                transcript and both halves of the contract are still declared: \(error.message)
                """)
        }

        #expect(control.calls.isEmpty, """
            THE ASSERTION THAT MATTERS. Something reached the process seam, so a worker ran on a \
            model nobody chose while the record says the caller's was honoured. Every other \
            assertion here is about wording: \(control.calls)
            """)
    }

    // MARK: Arm B — the row gained a mechanism the record has no model for

    @Test func `refuses an acknowledged follow up whose row has since gained a model`() async
        throws
    {
        // THE MIRROR. The record's route is exactCLI, so its model is nil and
        // there is none to honour — deriving one from the stored name is the
        // re-splitting `DispatchRoute` exists to stop. Today's `[cli.solo]`
        // declares `model_args`, so a FRESH dispatch to it is refused with
        // `modelRequired`; a follow-up that launched would run the exact command
        // that refusal was measured against, with the model flag pointing at
        // nothing at all.
        let before = try configured(Self.exactRow + "\n" + Self.bystanderRow)
        let after = try configured(Self.exactRowThatGainedAModel + "\n" + Self.bystanderRow)
        let predecessor = try await plant(
            named: "solo", route: .exactCLI,
            running: try #require(before.backends["solo"]), issuing: "H-ACK-B")
        let acknowledgement = try await transitionRefusing(predecessor, under: after)

        do {
            let id = try await dispatcher(after).followUp(predecessor.value, task: "continue",
                                                          acknowledging: acknowledgement)
            let started = control.spawns.first?.invocation.arguments ?? []
            Issue.record("""
                an acknowledged follow-up LAUNCHED against a row that now takes a dispatch-time \
                model, with no model to give it. A fresh dispatch to `solo` is refused for this \
                exact reason; a follow-up may not be the one door that walks past it. Argv: \
                \(control.spawns.map(\.invocation.arguments))
                """)
            #expect(!started.contains(where: { $0.contains("{model}") }), """
                and the worker was handed the `{model}` token verbatim, which is the measured bug \
                this slice exists for arriving through `follow_up`: \(started)
                """)
            await endEveryWorker([id])
        } catch {
            // A PLAIN `catch`, and the reason is not style. `followUp` uses
            // typed throws, so `catch let error as Dispatcher.Failure` is a
            // pattern the compiler already knows is always true — and in Swift
            // 6.4 (swiftlang-6.4.0.27.1) that shape crashed the SIL ownership
            // verifier outright, in `SILGenCleanup`, taking the whole
            // CoworkKitTests target with it. `swiftc -parse` cannot see it: the
            // parse succeeds and the abort happens later, in SILGen. Every test
            // in the repository stopped building over one redundant cast.
            #expect(error.kind == "refused", """
                a row the user edited is the caller's to correct: \(error.message)
                """)
            #expect(error.message.lowercased().contains("model"), """
                refused, and never says a MODEL is what is missing — which is the whole of what \
                anybody has to do differently: \(error.message)
                """)
            #expect(error.message.contains("solo"), """
                and it does not name the row it is about: \(error.message)
                """)
        }

        #expect(control.calls.isEmpty, """
            a worker started for a row that declares a model flag and was given no model. That is \
            the command the spike measured reaching a real agent as `-m opencode/{model}`: \
            \(control.calls)
            """)
    }

    // MARK: The control — an acknowledgement still buys the launch it is for

    @Test func `still launches an acknowledged follow up that keeps the model mechanism`() async
        throws
    {
        // WITHOUT THIS the two rules above are satisfiable by refusing every
        // acknowledged follow-up, which would delete the acknowledgement path
        // and pass the whole file. The row's `args` moved and its `model_args`
        // did not, so there is somewhere to put the recorded model — and the
        // model that reaches the worker is the one the RECORD kept, never
        // today's default and never a re-split of the stored name.
        let before = try configured(Self.modelAwareRow + "\n" + Self.bystanderRow)
        let after = try configured("""
        [cli.zen]
        executable = "/bin/sh"
        args = ["go", "{task}"]
        task_delivery = "argv"
        model_args = ["-m", "opencode/{model}"]
        continuation_field = "session_id"
        resume_args = ["--resume", "{resume}"]

        """ + Self.bystanderRow)
        let predecessor = try await plant(
            named: "zen/big-pickle", route: .modelCLI(row: "zen", model: "big-pickle"),
            running: try #require(before.backends["zen"]), issuing: "H-ACK-C")
        let acknowledgement = try await transitionRefusing(predecessor, under: after)

        let id = try await dispatcher(after).followUp(predecessor.value, task: "continue",
                                                      acknowledging: acknowledgement)
        let spawn = try #require(control.spawns.first, """
            an acknowledged follow-up to a row that still takes a model launched nothing. The \
            caller asked their user, came back naming this exact transition, and the mechanism \
            the model needs is still declared
            """)

        #expect(spawn.invocation.arguments.contains("opencode/big-pickle"), """
            the follow-up launched WITHOUT the model the record kept, which is the same silent \
            drop wearing the acknowledgement's clothes: \(spawn.invocation.arguments)
            """)
        #expect(spawn.invocation.arguments.contains("H-ACK-C"), """
            and the handle the predecessor issued was not sent back: \(spawn.invocation.arguments)
            """)
        await endEveryWorker([id])
    }
}

//: @use-case:end dispatch.model.an_acknowledged_change_cannot_drop_the_model
