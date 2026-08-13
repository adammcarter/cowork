//: @use-case:dispatch.model.the_record_keeps_the_route_and_never_resplits_the_name
// `@testable` to measure a fingerprint the way a dispatch does and to mint the
// identifiers a planted record is filed under — both internal on purpose.
@testable import CoworkKit
import Foundation
import Testing

/// The record keeps WHICH ROUTE was taken and WHICH MODEL ran, decided once at
/// dispatch and never derived again — and an absent route is history at an old
/// version and damage at the current one.
///
/// v2 said the stored backend string was enough, because a record already keeps
/// the whole `zen/big-pickle`. Round 2 showed why that is wrong, with the
/// argument that killed precedence in round 1:
///
/// ```
///   [cli."zen/big-pickle"]   exact row, wins outright, NO model
///   [cli.zen]                model-aware
///         │
///         └── dispatch zen/big-pickle  →  the EXACT row runs
///                 │
///                 └── user later deletes the exact row
///                         │
///                         └── follow_up re-splits the string, finds [cli.zen],
///                             and continues against a DIFFERENT backend and a
///                             model nobody chose
/// ```
///
/// **Round 5 named the case below `does not become an endpoint dispatch` as the
/// single behaviour most likely to be wrong while a plausible suite still
/// passes.** The reason it is answerable at all was there the whole time, read
/// from the source rather than inferred: `Dispatcher.swift:407` — an endpoint
/// dispatch stores no continuation; `:474` — the CLI launch path is the ONLY
/// writer of one; `:844` — `follow_up` cannot proceed without one. So a legacy
/// record that reaches resolution inside `follow_up` **has** a continuation, and
/// only a CLI dispatch can have produced one. The transport is established by
/// the bytes, not by today's file.
///
/// | A legacy slash-bearing record reaching `follow_up` | Resolve |
/// |---|---|
/// | a `[cli.*]` row of that exact name exists today | to that row |
/// | it does not | refused, as an unavailable backend already is |
/// | a `[provider.*]` matches the prefix | **irrelevant — never eligible** |
///
/// And the second half is the `versionThatDemandsACause` scar, reused verbatim:
/// **`version` gates the DEMAND and never the contradiction.**
///
/// The restart-and-same-model half of this row is a JOURNEY rather than a unit
/// test, and deliberately: it needs a real worker to issue a real handle, and a
/// fake process seam writes nothing to a pipe.
@Suite
struct TheRecordKeepsTheRouteAndNeverResplitsTheNameTests {

    private let root: URL
    private let store: FileSystemDispatchRecords
    private let registry: Registry
    private let control = RecordingProcessControl()
    private let events = RecordingProcessEventSource()

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("model-route-\(UUID().uuidString)")
        store = try FileSystemDispatchRecords(root: root)
        registry = Registry(records: store, owner: Epoch.minted())
    }

    private func configured(_ toml: String) throws -> Configuration {
        do {
            return try Configuration.read(source: toml)
        } catch {
            Issue.record("""
                the configuration under test did not load, so there was nothing to resolve \
                against: \(error)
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

    // MARK: The world, before and after somebody edits their file

    /// The exact row, whole, with both halves of the continuation contract. It
    /// carries no model mechanism at all — its name simply happens to contain a
    /// slash, which is the entire point.
    private static let exactRow = """
    [cli."zen/big-pickle"]
    executable = "/bin/sh"
    args = ["whole", "{task}"]
    task_delivery = "argv"
    continuation_field = "session_id"
    resume_args = ["--resume", "{resume}"]
    """

    /// The provider somebody adds later, for something unrelated.
    private static let providerRow = """
    [provider.zen]
    base_url = "http://127.0.0.1:1/v1"
    kind = "openai_compatible"
    """

    /// A row that has to exist under every configuration, so a refusal always
    /// has something to offer as an alternative and no arm reads the same by
    /// accident.
    private static let bystanderRow = """
    [cli.helper]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"
    """

    // MARK: Planting a record from before this slice existed

    /// The keys a PRE-SLICE writer put in `record.json`, spelled out here rather
    /// than read off the build under test.
    ///
    /// Spelled out on purpose, and it is what makes the tests below independent
    /// of whatever the route field ends up being CALLED: filtering a record down
    /// to this set removes the route however it is spelt, so no test here has to
    /// guess at a key name the design never fixed. It is also the drift signal —
    /// a later slice that adds a field and does not revisit this list will find
    /// its field silently stripped by these fixtures and the failure will say so.
    private static let preSliceKeys: Set<String> = [
        "version", "id", "backend", "task",
        "workspacePath", "workspaceDevice", "workspaceInode",
        "state", "verdictState", "verdictDiagnostics", "verdictStrength",
        "output", "generation", "containment", "sawEOF", "settlement", "owner",
        "timeoutLimit", "timeoutPhase", "cancellationCause",
        "sessionDriver", "sessionDriverVersion", "sessionDriverFingerprint",
        "sessionCurrentTurn", "sessionLastSuccessfulTurn", "sessionInputTransfer",
        "captureState", "captureDetail",
        "standingProse", "standingBytes",
        "standingCarrierPath", "standingCarrierDevice", "standingCarrierInode",
        "standingOffered", "standingCleanup",
        "continuation",
    ]

    /// The version a PRE-SLICE build wrote. Four, because that is what
    /// `TerminalCause.versionThatDemandsACause` has been since the terminal-cause
    /// rule landed and nothing has moved it since.
    private static let preSliceVersion = 4

    private func recordFile(_ id: DispatchID) -> URL {
        root.appendingPathComponent(id.value).appendingPathComponent("record.json")
    }

    private func storedJSON(_ id: DispatchID) throws -> [String: Any] {
        let bytes = try Data(contentsOf: recordFile(id))
        let object = try JSONSerialization.jsonObject(with: bytes)
        return try #require(object as? [String: Any], "record.json is not an object")
    }

    private func rewrite(_ id: DispatchID, _ stored: [String: Any]) throws {
        try JSONSerialization.data(withJSONObject: stored).write(to: recordFile(id))
    }

    /// This record as a build BEFORE this slice would have written it: every key
    /// that build knew, at the version it stamped, and nothing else.
    @discardableResult
    private func agedToTheGrammarBefore(_ id: DispatchID) throws -> [String: Any] {
        var stored = try storedJSON(id).filter { Self.preSliceKeys.contains($0.key) }
        stored["version"] = Self.preSliceVersion
        try rewrite(id, stored)
        return stored
    }

    /// A finished CLI dispatch of `name`, written down as a pre-slice build
    /// would have written it — a real continuation fingerprint measured against
    /// the row that really ran, and a real handle in the transcript.
    private func plantLegacyDispatch(named name: String, running descriptor: Descriptor,
                                     issuing handle: String) async throws -> DispatchID {
        let id = DispatchID()
        let evidence = ContinuationEvidence(
            fingerprint: ContinuationFingerprint.measuring(
                name, descriptor, committing: await registry.continuationCommitment()))
        _ = try store.write(DispatchRecord(id: id, backend: name, task: "the earlier work",
                                           workspace: nil, continuation: evidence))
        // Handed over before it is settled: `queued` cannot reach `succeeded`,
        // because success means a worker ran and none did (ADR 018 clause 1).
        _ = try store.start(id)
        _ = try store.settle(
            id, as: Verdict(state: .succeeded, strength: .exitCodeOnly),
            with: RetainedOutput(standardOutput: Transcript(
                text: #"{"session_id":"\#(handle)","text":"done"}"#)))
        try agedToTheGrammarBefore(id)
        return id
    }

    // MARK: The one round 5 singled out

    @Test func `a legacy record whose exact row was replaced by a provider is never an endpoint`()
        async throws
    {
        // THE FIRST FAILING TEST OF THIS SLICE, and the design says why: this is
        // the behaviour most likely to be wrong while a plausible suite still
        // passes. The record was written by a `[cli."zen/big-pickle"]` dispatch;
        // the user has since deleted that row and added `[provider.zen]`. The
        // pre-slice rule, re-run against today's file, resolves the SAME record
        // as an ENDPOINT — and `Dispatcher.swift:810` does exactly that today.
        //
        // It cannot be one. Only a CLI dispatch ever wrote the continuation
        // evidence this record is holding, so the transport is established by
        // the bytes rather than by a file somebody edited afterwards.
        let before = try configured(Self.exactRow + "\n" + Self.bystanderRow)
        let after = try configured(Self.providerRow + "\n" + Self.bystanderRow)
        let predecessor = try await plantLegacyDispatch(
            named: "zen/big-pickle",
            running: try #require(before.backends["zen/big-pickle"]),
            issuing: "H-LEGACY-1")

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(after).followUp(predecessor.value, task: "continue")
        }
        let refusal = try #require(failure)

        #expect(!refusal.message.contains("follow_up.endpoint_has_no_continuation"), """
            a CLI record was refused as an ENDPOINT dispatch. That reason is about models and \
            has nothing to do with why this record cannot be continued — and it also narrows a \
            hazard already in the shipped build: a deleted exact row replaced by a same-named \
            provider makes `follow_up` answer with the wrong reason entirely: \(refusal.message)
            """)
        #expect(refusal.message.contains("follow_up.backend_not_visible"), """
            it is refused as an UNAVAILABLE BACKEND, by the name a caller branches on — the same \
            answer a masked or deleted row already gets, because that is exactly what has \
            happened here: \(refusal.message)
            """)
        #expect(refusal.message.contains("zen/big-pickle"), """
            the refusal does not name the backend the record kept: \(refusal.message)
            """)
        #expect(refusal.message.contains("helper"), """
            and it does not offer what this project can still reach, so the caller is told no \
            and nothing else: \(refusal.message)
            """)
        #expect(control.calls.isEmpty, "a refused follow-up reached the process seam")
    }

    @Test func `a legacy record whose exact row still exists resolves to that row and launches`()
        async throws
    {
        // The MIRROR, and without it the rule above is satisfiable by refusing
        // every legacy follow-up. A follow-up that legitimately works today
        // keeps working — and a `[provider.zen]` sitting beside the exact row
        // changes nothing, because a provider is never eligible for a record
        // that carries continuation evidence.
        let before = try configured(Self.exactRow + "\n" + Self.bystanderRow)
        let after = try configured(Self.exactRow + "\n" + Self.providerRow + "\n"
            + Self.bystanderRow)
        let predecessor = try await plantLegacyDispatch(
            named: "zen/big-pickle",
            running: try #require(before.backends["zen/big-pickle"]),
            issuing: "H-LEGACY-2")

        let id = try await dispatcher(after).followUp(predecessor.value, task: "continue")
        let spawn = try #require(control.spawns.first, """
            nothing launched. The exact row is in the file, the record carries a handle, and the \
            fingerprint is the one that ran — so this follow-up has to go through
            """)

        #expect(spawn.invocation.arguments.first == "whole", """
            the follow-up launched something other than the exact row it was recorded against: \
            \(spawn.invocation.arguments)
            """)
        #expect(spawn.invocation.arguments.contains("H-LEGACY-2"), """
            the handle the predecessor issued was not sent back: \(spawn.invocation.arguments)
            """)
        #expect(!spawn.invocation.arguments.contains("big-pickle"), """
            `big-pickle` was injected as a MODEL into a row the user named whole. The record \
            keeps a route, and re-splitting the stored name is the reconstruction this rule \
            exists to stop: \(spawn.invocation.arguments)
            """)
        await endEveryWorker([id])
    }

    // MARK: The version gates the demand and never the contradiction

    @Test func `a record this build writes for a model dispatch carries more than the old shape`()
        async throws
    {
        // The positive half, and it is the one that fails today. A model-CLI
        // dispatch has to write down WHICH ROUTE was taken and WHICH MODEL ran,
        // so the bytes it produces cannot be a pre-slice record wearing a new
        // version number. Asserted as "the record lost something when filtered
        // to the old key set" rather than by naming the field, because the
        // design fixes that the route is RECORDED and not what it is called.
        let file = try configured("""
        [cli.zen]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        model_args = ["-m", "opencode/{model}"]
        """)

        let id = try await dispatcher(file).dispatch(task: "the work", backend: "zen/big-pickle",
                                                     workspace: .unconfined)
        await endEveryWorker([id])
        let written = try storedJSON(id)

        #expect(!Set(written.keys).subtracting(Self.preSliceKeys).isEmpty, """
            this build wrote a model-CLI dispatch down using nothing but the keys a PRE-SLICE \
            build had. Re-splitting `zen/big-pickle` at follow-up time is then the only way to \
            recover what ran, and reconstruction can disagree with what actually ran — which is \
            the whole reason the route is stored. Keys written: \(written.keys.sorted())
            """)
        // OUTSIDE `backend` and `task`, which is the whole correction here. The
        // first version of this assertion searched the whole record for
        // `big-pickle` and passed against a build with none of the slice in it,
        // because `backend` has held `zen/big-pickle` since long before this
        // change. What has to be true is that the model is recoverable WITHOUT
        // re-splitting the name.
        let beyondTheName = written.filter { $0.key != "backend" && $0.key != "task" }

        #expect(String(describing: beyondTheName).contains("big-pickle"), """
            the model appears nowhere in the record except inside the backend NAME, so a later \
            process holding nothing but the file has to re-split that name to recover it — and \
            reconstruction disagreeing with what actually ran is the entire reason this field \
            exists. Keys beyond the name: \(beyondTheName.keys.sorted())
            """)
    }

    @Test func `an endpoint record reads back with the provider as the name and the model as the model`()
        async throws
    {
        // The record's route is written by one build and read by another, and
        // the two halves of `provider/model` are both strings — so nothing but a
        // round trip can establish that they come back the way round they went
        // in. A build that read them crossed answers every question about this
        // record with the other half: `route.model` becomes the PROVIDER, and a
        // caller reading a settled dispatch is told a model nobody has.
        //
        // The two words are deliberately unmistakable for one another. `acme`
        // is no kind of model name and `zephyr-9` is no kind of provider name,
        // so a swap cannot read as plausible and cannot be argued about.
        //
        // Port 1 on the loopback, which nothing may listen on: what is under
        // test is the ADMISSION and the bytes it writes down. The request going
        // nowhere settles the record afterwards and takes the route with it
        // unchanged.
        let file = try configured("""
        [provider.acme]
        base_url = "http://127.0.0.1:1/v1"
        kind = "openai_compatible"

        """ + Self.bystanderRow)

        let id = try await dispatcher(file).dispatch(task: "the work", backend: "acme/zephyr-9",
                                                     workspace: .unconfined)
        await endEveryWorker([id])
        #expect(control.calls.isEmpty, """
            a provider dispatch reached the process seam. There is no process image in a \
            provider row, so anything spawned here was assembled out of a name: \(control.calls)
            """)

        // Through the store, not through the value the dispatcher was holding:
        // the whole claim is that a LATER reader holding nothing but the file
        // recovers what ran.
        let onDisk = try store.record(id)
        let read = try #require(onDisk, """
            the store has no record for the endpoint dispatch it just admitted
            """)
        guard case let .provider(name, model) = read.route else {
            Issue.record("""
                a `provider/model` dispatch came back from the disk as \(read.route), which is \
                not an endpoint route at all — so nothing here says which provider ran or which \
                model it was asked for
                """)
            return
        }

        #expect(name == "acme", """
            the route names `\(name)` as the provider. The record was written for `acme/zephyr-9` \
            and a later reader holding this file would send the work to a host named after a \
            model: name=\(name), model=\(model)
            """)
        #expect(model == "zephyr-9", """
            the route names `\(model)` as the model. A caller reading a settled endpoint dispatch \
            is told it ran on a model nobody named — and `follow_up` would carry that same word \
            forward as the thing to run: name=\(name), model=\(model)
            """)
        #expect(read.route.model == "zephyr-9", """
            and the model a reader gets WITHOUT taking the route apart disagrees with the \
            dispatch: \(String(describing: read.route.model))
            """)
    }

    @Test func `a record at the current version with no route is refused as damage`() async
        throws
    {
        // A partial write, an older binary re-installing a record it did not
        // understand, two binaries sharing a records root — every one of them
        // produces a record whose version says it should carry a route and does
        // not. Refused, never quietly downgraded into "no model": that downgrade
        // is what makes damage into a plausible lie, and the comment on
        // `versionThatDemandsACause` is the monument to having done it once.
        let file = try configured("""
        [cli.zen]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        model_args = ["-m", "opencode/{model}"]
        """)
        let id = try await dispatcher(file).dispatch(task: "the work", backend: "zen/big-pickle",
                                                     workspace: .unconfined)
        await endEveryWorker([id])

        // The old key set at the version this build stamped: the one combination
        // no correct writer has ever produced.
        let written = try storedJSON(id)
        var damaged = written.filter { Self.preSliceKeys.contains($0.key) }
        damaged["version"] = written["version"]
        try rewrite(id, damaged)

        // `cannotRead` by NAME, not merely "some fault". The two cases are
        // different statements — "the record is there and cowork cannot make
        // sense of it" versus "cowork could not write" — and only the first is
        // what damaged bytes mean. A test that accepted either would pass
        // against a build that failed for a reason of its own.
        do {
            let read = try store.record(id)
            Issue.record("""
                a record whose version says it carries a route, and which carries none, was read \
                back as though it were ordinary history: \(String(describing: read))
                """)
        } catch let fault as DispatchRecordFault {
            guard case .cannotRead = fault else {
                Issue.record("refused as \(fault), which is not what unreadable bytes mean")
                return
            }
        }
    }

    @Test func `a record at an older version with no route is history and still reads`() async
        throws
    {
        // The other half of the gate, and without it the rule condemns real
        // history as damage. `provider/model` dispatch shipped long before this
        // slice, so records holding `nvidia/meta/llama-3.1-8b-instruct` with no
        // route already exist on disk — and every ordinary CLI dispatch anybody
        // has ever run is one too. Absence proves only that the record was
        // written before routes were recorded, and it licenses re-derivation
        // under the PRE-SLICE grammar.
        let file = try configured(Self.bystanderRow)
        let id = try await dispatcher(file).dispatch(task: "the work", backend: "helper",
                                                     workspace: .unconfined)
        await endEveryWorker([id])
        try agedToTheGrammarBefore(id)

        let read = try store.record(id)

        #expect(read?.backend == "helper", """
            a record written by a build that had no routes to record became unreadable. Every \
            dispatch on every user's disk is one of these: \(String(describing: read))
            """)
        #expect(read?.state.isTerminal == true,
                "and it did not come back with the ending it was settled with")
    }

    @Test func `a legacy endpoint record is still an endpoint record`() async throws {
        // Round 3's correction to v3, kept as a guard. v3 said an absent route
        // meant exact-name CLI, which would have broken every
        // `nvidia/meta/llama-3.1-8b-instruct` record already on disk. The
        // pre-slice grammar had two outcomes and could never produce a
        // model-CLI route, and this pins the one it CAN produce: a record with
        // no continuation evidence at all, whose provider is still declared, is
        // an endpoint record and is refused as one.
        let file = try configured(Self.providerRow + "\n" + Self.bystanderRow)
        let id = DispatchID()
        _ = try store.write(DispatchRecord(id: id, backend: "zen/big-pickle",
                                           task: "the earlier work", workspace: nil))
        _ = try store.start(id)
        _ = try store.settle(id, as: Verdict(state: .succeeded, strength: .exitCodeOnly),
                             with: nil)
        try agedToTheGrammarBefore(id)

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(file).followUp(id.value, task: "continue")
        }
        let refusal = try #require(failure)

        #expect(refusal.message.contains("follow_up.endpoint_has_no_continuation"), """
            a record whose provider is still declared and which carries no continuation evidence \
            is an ENDPOINT record, and must be refused by that name — accepting any refusal here \
            would pass against a build that refuses it for an unrelated reason: \(refusal.message)
            """)
        #expect(control.calls.isEmpty, """
            a record that never carried continuation evidence launched a worker: \(control.calls)
            """)
    }

    // MARK: Round 5's mirror — an endpoint record whose name a CLI row now claims

    @Test func `a legacy endpoint record does not become a CLI dispatch when a row claims its name`()
        async throws
    {
        // THE MIRROR OF THE CASE ABOVE, and the one the review found missing.
        // The record was a PROVIDER dispatch. The user has since deleted
        // `[provider.elsewhere]` and added an exact `[cli."elsewhere/x"]` — so
        // today's file says the name is a CLI row, and the bytes say the work was
        // an HTTP request.
        //
        // The bytes win. Only a CLI dispatch ever writes continuation evidence
        // (`Dispatcher.swift:474`), and this record has none — so it cannot be
        // continued, and a build that resolved it by asking today's file which
        // rows exist would hand a WORKER a handle no worker ever issued.
        //
        // The output deliberately carries a plausible `session_id`, because a
        // build that read handles out of the transcript rather than out of the
        // record's own evidence would find one here and launch on it.
        let file = try configured("""
        [cli."elsewhere/x"]
        executable = "/bin/sh"
        args = ["whole", "{task}"]
        task_delivery = "argv"
        continuation_field = "session_id"
        resume_args = ["--resume", "{resume}"]

        """ + Self.bystanderRow)
        let id = DispatchID()
        _ = try store.write(DispatchRecord(id: id, backend: "elsewhere/x",
                                           task: "the earlier request", workspace: nil))
        _ = try store.start(id)
        _ = try store.settle(
            id, as: Verdict(state: .succeeded, strength: .exitCodeOnly),
            with: RetainedOutput(standardOutput: Transcript(
                text: #"{"session_id":"NOT-A-HANDLE-ANYTHING-ISSUED","text":"an answer"}"#)))
        try agedToTheGrammarBefore(id)

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(file).followUp(id.value, task: "continue")
        }
        let refusal = try #require(failure)

        #expect(control.calls.isEmpty, """
            a worker was LAUNCHED for a record that was an HTTP request. The transport swapped \
            underneath a stored dispatch because a row of that name exists today, which is the \
            reconstruction hazard facing the other way: \(control.calls)
            """)
        #expect(refusal.message.contains("follow_up.no_continuation_handle"), """
            it is refused because there is nothing to send back — the record carries no \
            continuation evidence, and a `session_id` sitting in a transcript is not one. A guess \
            is not a handle: \(refusal.message)
            """)
    }

    // MARK: Why the route field exists at all

    @Test func `a record this build wrote is not re-split when its exact row is deleted`() async
        throws
    {
        // THE REASON THE ROUTE IS STORED, and nothing pinned it. The record is
        // written by THIS build against the exact row `[cli."zen/big-pickle"]`,
        // so its route is exactCLI and its model is none. The user then deletes
        // that row, leaving a model-aware `[cli.zen]` behind.
        //
        // ```
        //   re-split the stored name  →  [cli.zen], model `big-pickle`
        //                                a different backend, a model nobody chose
        //   read the stored route     →  exactCLI, and that row is gone
        //                                refused, as an unavailable backend is
        // ```
        //
        // Both answers are plausible and only one is honest. This is the case
        // v2 believed the stored string covered, and round 2 showed it does not.
        let before = try configured(Self.exactRow + "\n" + Self.bystanderRow)
        let id = try await dispatcher(before).dispatch(task: "the work",
                                                       backend: "zen/big-pickle",
                                                       workspace: .unconfined)
        await endEveryWorker([id])

        let after = try configured("""
        [cli.zen]
        executable = "/bin/sh"
        args = ["different", "{task}"]
        task_delivery = "argv"
        model_args = ["-m", "opencode/{model}"]
        continuation_field = "session_id"
        resume_args = ["--resume", "{resume}"]

        """ + Self.bystanderRow)

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(after).followUp(id.value, task: "continue")
        }
        let refusal = try #require(failure)

        #expect(refusal.message.contains("follow_up.backend_not_visible"), """
            the record was resolved by re-splitting its stored NAME: `zen/big-pickle` becomes \
            `[cli.zen]` plus a model, and the follow-up continues against a different backend and \
            a model nobody chose. The route was decided once at dispatch and must not be derived \
            again: \(refusal.message)
            """)
        #expect(!refusal.message.contains("follow_up.backend_changed"), """
            and it is not a fingerprint diff either — that answer would invite an acknowledgement \
            that permits exactly the swap this rule forbids: \(refusal.message)
            """)
        #expect(control.spawns.count == 1, """
            the follow-up LAUNCHED. One spawn belongs to the original dispatch; a second one is \
            `[cli.zen]` running with `-m opencode/big-pickle`, which is a backend the caller never \
            named and a model nobody chose. Argv of everything started: \
            \(control.spawns.map(\.invocation.arguments))
            """)
    }
}

//: @use-case:end dispatch.model.the_record_keeps_the_route_and_never_resplits_the_name
