@testable import CoworkKit
import Foundation
import Testing

/// The gates on the RUN (ADR 027 clauses 4, 5 and 9), driven through the
/// registry — the product path: an ending is claimed, its evidence settles,
/// and only a COMMITTED settle may spawn the teardown. Every gate that holds
/// keeps the directory, and a held directory writes NO fact, because nothing
/// happened.
///
/// The runner here is real — a real bash hook, a real reclaim against a real
/// root — while the endings are staged, because the six terminal states cannot
/// all be reached through a real worker on demand. Everything destructive runs
/// against a throwaway root in a temp directory, with the canary asserted
/// around it.
@Suite
struct WorkspaceTeardownGateTests {
    private static let deletionCanary = URL(fileURLWithPath: "/tmp/cowork-must-not-exist")

    private let stage: URL
    private let root: WorkspaceRoot
    private let store: FileSystemDispatchRecords
    private let registry: Registry
    /// The epoch this suite's registry writes under — held, because what a
    /// reader is told about a teardown in flight depends on whether the run
    /// that began it is the run doing the reading.
    private let epoch: Epoch

    init() throws {
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        stage = FileManager.default.temporaryDirectory
            .appendingPathComponent("teardown-gates-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        root = try WorkspaceRoot(at: stage.appendingPathComponent("root", isDirectory: true))
        store = try FileSystemDispatchRecords(
            root: stage.appendingPathComponent("records", isDirectory: true))
        epoch = Epoch.minted()
        registry = Registry(records: store, owner: epoch,
                            teardown: TeardownRunner(control: RealProcessControl(),
                                                     root: root))
    }

    // MARK: Staging

    /// A provisioned dispatch with a declared teardown: a real directory under
    /// the throwaway root, and the record that owns it.
    private func provisionedDeclared(
        argv: [String], endings: Set<DispatchState> = TeardownDeclaration.defaultEndings,
        declared: Bool = true
    ) throws -> (record: DispatchRecord, directory: URL) {
        let id = DispatchID()
        let workspace = try root.provision(for: id)
        let record = DispatchRecord(
            id: id, backend: "helper", task: "work",
            workspace: ResolvedWorkspace(path: workspace.path.path,
                                         identity: workspace.identity),
            provisioned: true,
            teardown: declared ? TeardownDeclaration(argv: argv, endings: endings) : nil)
        return (record, workspace.path)
    }

    /// A staged bash hook. `$1` is what `{workspace}` substitutes; the body
    /// decides what to do with it. Bash, never sh, and staged as a file so no
    /// quoting layer sits between the test and what runs.
    private func hook(_ name: String, body: String) throws -> String {
        let file = stage.appendingPathComponent("\(name).sh")
        try "#!/bin/bash\n\(body)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: file.path)
        return file.path
    }

    /// Drive one staged record to a settled ending through the product path:
    /// admit, hand over, claim, settle evidence.
    private func settle(_ record: DispatchRecord, as verdict: Verdict,
                        containment: Containment = .clean) async throws {
        _ = try await registry.admit(record)
        _ = try await registry.handedOver(record.id)
        let claim = await registry.claim(record.id, verdict)
        guard case .won = claim else {
            Issue.record("the staged ending was not committed: \(claim)")
            return
        }
        await registry.settleEvidence(
            record.id, output: RetainedOutput(standardOutput: Transcript(text: "said")),
            containment: containment, sawEOF: .yes)
    }

    private static let succeeded = Verdict(state: .succeeded, strength: .exitCodeOnly)

    /// The five endings outside the default set, each as its own store-legal
    /// verdict.
    private static let keptByDefault: [Verdict] = [
        Verdict(state: .failed, diagnostics: ["cli.exit", "exit=3"], strength: .exitCodeOnly),
        Verdict(state: .cancelled, diagnostics: ["cancelled.caller_requested"],
                strength: .exitCodeOnly, cause: .cancelled(.callerRequested)),
        Verdict(state: .needsInput, diagnostics: ["declared.needs_input"],
                strength: .declared),
        Verdict(state: .blocked, diagnostics: ["declared.blocked"], strength: .declared),
        Verdict(state: .timedOut, diagnostics: ["deadline"], strength: .exitCodeOnly,
                cause: .timedOut(limit: .total, phase: nil)),
    ]

    /// The two states a caller most plausibly widens to, each as its verdict.
    private static let widened: [Verdict] = [
        Verdict(state: .failed, diagnostics: ["cli.exit", "exit=3"], strength: .exitCodeOnly),
        Verdict(state: .cancelled, diagnostics: ["cancelled.shutdown"],
                strength: .exitCodeOnly, cause: .cancelled(.shutdown)),
    ]

    // MARK: The golden gate: hook first, reclaim after

    @Test func `a succeeded declared dispatch runs the hook first and the reclaim after`()
        async throws {
        let marker = stage.appendingPathComponent("order-marker").path
        let probe = try hook("probe", body: """
            if [ -d "$1" ]; then echo dir-present > \(marker); else echo dir-absent > \(marker); fi
            """)
        let (record, directory) = try provisionedDeclared(argv: [probe, "{workspace}"])

        try await settle(record, as: Self.succeeded)
        // The drain is the barrier: shutdown returns only once every tracked
        // teardown has written its fact (risk R6's mechanism, used here as
        // the test's synchronisation).
        await registry.shutdown()

        let spoken = try? String(contentsOfFile: marker, encoding: .utf8)
        #expect(spoken?.trimmingCharacters(in: .whitespacesAndNewlines) == "dir-present", """
            the caller's hook runs FIRST, while its directory still exists — \
            marker: \(spoken ?? "never written")
            """)
        #expect(!FileManager.default.fileExists(atPath: directory.path),
                "cowork's reclaim runs AFTER the hook, and the directory is gone")
        let settled = try #require(try store.record(record.id))
        #expect(settled.teardownFact?.hook?.exit == 0)
        #expect(settled.teardownFact?.reclaim == .removed)
        #expect(settled.state == .succeeded, "teardown never rewrites the outcome")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    @Test(arguments: widened)
    func `a widened set runs teardown on the added ending`(verdict: Verdict) async throws {
        let (record, directory) = try provisionedDeclared(
            argv: [try hook("quiet", body: "exit 0"), "{workspace}"],
            endings: [.succeeded, .failed, .cancelled])

        try await settle(record, as: verdict)
        await registry.shutdown()

        #expect(!FileManager.default.fileExists(atPath: directory.path), """
            \(verdict.state.rawValue) is IN this dispatch's recorded set, so its \
            directory goes — a widened `cancelled` covers the shutdown drain on purpose
            """)
        #expect(try #require(try store.record(record.id)).teardownFact?.reclaim == .removed)
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    // MARK: The gates that hold (arrival-green guards)

    @Test(arguments: keptByDefault)
    func `an ending outside the recorded set keeps the directory`(verdict: Verdict)
        async throws {
        // GUARD — green from the skeleton onward, and the pin that matters
        // once the trigger exists: ADR 027 clause 4's default answers every
        // one of these with "a person may need to inspect it".
        let (record, directory) = try provisionedDeclared(
            argv: [try hook("quiet", body: "exit 0"), "{workspace}"])

        try await settle(record, as: verdict)
        await registry.shutdown()

        #expect(FileManager.default.fileExists(atPath: directory.path),
                "\(verdict.state.rawValue) is not in the default set, and the directory stays")
        #expect(try #require(try store.record(record.id)).teardownFact == nil,
                "a gate that held writes no fact — nothing happened")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    @Test(arguments: [Containment.fault, Containment.unchecked])
    func `a containment that is not clean suppresses teardown`(containment: Containment)
        async throws {
        // GUARD — green from the skeleton onward. ADR 027 clause 5: cowork
        // does not delete a directory it cannot prove is idle, and `clean` is
        // only the absence of a KNOWN fault — fault and unchecked are both
        // reasons to keep the directory, not degrees of permission.
        let (record, directory) = try provisionedDeclared(
            argv: [try hook("quiet", body: "exit 0"), "{workspace}"])

        try await settle(record, as: Self.succeeded, containment: containment)
        await registry.shutdown()

        #expect(FileManager.default.fileExists(atPath: directory.path))
        #expect(try #require(try store.record(record.id)).teardownFact == nil)
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

//: @use-case:dispatch.workspace.teardown_after_a_run_waits_for_containment_and_says_so
    @Test(arguments: [(Containment.fault, "containment_fault"),
                      (Containment.unchecked, "containment_unchecked")])
    func `a suppressed teardown keeps its directory AND says which gate held it`(
        containment: Containment, held: String
    ) async throws {
        // Both halves of the row, in one place and through the product path.
        // They were proven in two different suites — the directory here, the
        // account next door — and only one of them was named as the row's
        // evidence, so the row claimed something no verifier of its own
        // performed.
        let (record, directory) = try provisionedDeclared(
            argv: [try hook("quiet-suppressed", body: "exit 0"), "{workspace}"])

        try await settle(record, as: Self.succeeded, containment: containment)
        await registry.shutdown()

        #expect(FileManager.default.fileExists(atPath: directory.path),
                "cowork does not delete a directory it cannot prove is idle (clause 5)")
        let rendered = try Status(records: store, owner: epoch).of(record.id).rendered
        #expect(rendered.contains("teardown-held-by: \(held)"), """
            and the dispatch's own account derives WHICH gate held it rather than \
            leaving a caller to notice the directory on disk: \(rendered)
            """)
        #expect(!rendered.contains("teardown-hook"),
                "nothing ran, so nothing about a hook is reported")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }
//: @use-case:end dispatch.workspace.teardown_after_a_run_waits_for_containment_and_says_so

    @Test func `an undeclared dispatch is never torn down`() async throws {
        // GUARD — green from the skeleton onward, and the opt-in ruling
        // itself: neither key declared means NO teardown, and the directory
        // accumulating is the caller's stated choice, not a defect.
        let (record, directory) = try provisionedDeclared(argv: [], declared: false)

        try await settle(record, as: Self.succeeded)
        await registry.shutdown()

        #expect(FileManager.default.fileExists(atPath: directory.path))
        #expect(try #require(try store.record(record.id)).teardownFact == nil)
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    // MARK: The trigger fires only on a COMMITTED settle

    @Test func `an evidence install that is not committed keeps the directory`() async throws {
        // GUARD — green from the skeleton onward. Durability is half the
        // evidence gate: an install the store could not flush is one a power
        // cut un-writes, and a directory deleted on its strength is a delete
        // no surviving record explains.
        let unflushed = UnflushedEvidenceRecords(wrapping: store)
        let doubtful = Registry(records: unflushed, owner: Epoch.minted(),
                                teardown: TeardownRunner(control: RealProcessControl(),
                                                         root: root))
        let (record, directory) = try provisionedDeclared(
            argv: [try hook("quiet", body: "exit 0"), "{workspace}"])

        _ = try await doubtful.admit(record)
        _ = try await doubtful.handedOver(record.id)
        _ = await doubtful.claim(record.id, Self.succeeded)
        await doubtful.settleEvidence(
            record.id, output: RetainedOutput(standardOutput: Transcript(text: "said")),
            containment: .clean, sawEOF: .yes)
        await doubtful.shutdown()

        #expect(FileManager.default.fileExists(atPath: directory.path))
        #expect(try #require(try store.record(record.id)).teardownFact == nil)
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    @Test func `a settlement fault keeps the directory`() async throws {
        // GUARD — green from the skeleton onward. The other half of the
        // evidence gate: a settlement that faulted is evidence that is not
        // resolved, and unresolved evidence holds the directory (ADR 027
        // clause 9).
        let faulting = EvidenceFaultingRecords(wrapping: store)
        let broken = Registry(records: faulting, owner: Epoch.minted(),
                              teardown: TeardownRunner(control: RealProcessControl(),
                                                       root: root))
        let (record, directory) = try provisionedDeclared(
            argv: [try hook("quiet", body: "exit 0"), "{workspace}"])

        _ = try await broken.admit(record)
        _ = try await broken.handedOver(record.id)
        _ = await broken.claim(record.id, Self.succeeded)
        await broken.settleEvidence(
            record.id, output: RetainedOutput(standardOutput: Transcript(text: "said")),
            containment: .clean, sawEOF: .yes)
        await broken.shutdown()

        #expect(FileManager.default.fileExists(atPath: directory.path))
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    // MARK: The record says a teardown began BEFORE the hook runs

    @Test func `a teardown still running is not reported as one that will never run`()
        async throws {
        // The ordinary `wait` -> `status` flow. `settleEvidence` releases the
        // waiters as it returns, and the hook then has its whole life ahead of
        // it — up to the 60s bound — during which status said
        // `teardown: decided-not-run`, which MEANS it will not be run, and the
        // list row said the directory was being held on purpose. Both were
        // definite false statements, and the directory then vanished under the
        // caller who had read them.
        let slow = try hook("slow-status", body: "sleep 0.4")
        let (record, directory) = try provisionedDeclared(argv: [slow, "{workspace}"])

        try await settle(record, as: Self.succeeded)

        // Read here, exactly where a caller whose wait just returned reads.
        let midRun = try Status(records: store, owner: epoch).of(record.id).rendered
        #expect(midRun.contains("teardown: running"), """
            the trigger writes the started stage to the fact BEFORE it runs anything — \
            this repo's own record-before-action rule — so the record can say what is \
            happening rather than what will not happen
            """)
        #expect(!midRun.contains("teardown: decided-not-run"))
        #expect(!midRun.contains("teardown-reclaim"),
                "and nothing is predicted about a reclaim that has not run")
        #expect(FileManager.default.fileExists(atPath: directory.path),
                "the directory is still there while the hook is still in it")

        await registry.shutdown()

        let after = try Status(records: store, owner: epoch).of(record.id).rendered
        #expect(after.contains("teardown-reclaim: removed"),
                "and the same fact carries the outcome once there is one")
        #expect(!after.contains("teardown: running"))
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    @Test func `a gate that held still writes nothing at all`() async throws {
        // The started stage is written by the TRIGGER, which is behind every
        // gate — so a suppressed teardown keeps saying nothing happened, and
        // `decided-not-run` keeps its own narrower meaning: the gates
        // released, and nothing was ever started.
        let (record, directory) = try provisionedDeclared(
            argv: [try hook("quiet-start", body: "exit 0")])

        try await settle(record, as: Self.succeeded, containment: .fault)
        await registry.shutdown()

        #expect(try #require(try store.record(record.id)).teardownFact == nil,
                "a gate that held writes no fact, started stage included")
        #expect(FileManager.default.fileExists(atPath: directory.path))
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    // MARK: R6 — the drain waits for the fact

    @Test func `shutdown exits only after a pending teardown has written its fact`()
        async throws {
        let marker = stage.appendingPathComponent("slow-marker").path
        let slow = try hook("slow", body: """
            sleep 0.4
            echo finished > \(marker)
            """)
        let (record, directory) = try provisionedDeclared(argv: [slow, "{workspace}"])

        try await settle(record, as: Self.succeeded)
        // Immediately, while the hook is still sleeping. Shutdown owes the
        // drain: main exits only after every fact is written, or a fact — and
        // possibly a half-run reclaim — is silently lost with the process.
        await registry.shutdown()

        #expect(FileManager.default.fileExists(atPath: marker),
                "the drain waited for the hook rather than abandoning it mid-sleep")
        #expect(!FileManager.default.fileExists(atPath: directory.path),
                "and for the reclaim after it")
        let settled = try #require(try store.record(record.id))
        #expect(settled.teardownFact?.reclaim == .removed,
                "the fact is durable before shutdown returns")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }
}

// MARK: - Doubles for the evidence gate

/// Forwards every write to a real store and reports the evidence install as
/// visible but unproven — the durability a failed directory flush leaves.
private final class UnflushedEvidenceRecords: DispatchRecords, @unchecked Sendable {
    private let wrapped: FileSystemDispatchRecords

    init(wrapping wrapped: FileSystemDispatchRecords) {
        self.wrapped = wrapped
    }

    func write(_ record: DispatchRecord) throws -> Durability { try wrapped.write(record) }
    func write(_ record: DispatchRecord, owner: Epoch?) throws -> Durability {
        try wrapped.write(record, owner: owner)
    }
    func start(_ id: DispatchID) throws -> Durability { try wrapped.start(id) }
    func start(_ id: DispatchID, owner: Epoch?) throws -> Durability {
        try wrapped.start(id, owner: owner)
    }
    func launching(_ id: DispatchID, owner: Epoch?) throws -> Durability {
        try wrapped.launching(id, owner: owner)
    }
    func spawned(_ id: DispatchID, owner: Epoch?) throws -> Durability {
        try wrapped.spawned(id, owner: owner)
    }
    func settle(_ id: DispatchID, as verdict: Verdict,
                with output: RetainedOutput?) throws -> Durability {
        try wrapped.settle(id, as: verdict, with: output)
    }
    func settle(_ id: DispatchID, as verdict: Verdict, with output: RetainedOutput?,
                owner: Epoch?) throws -> Durability {
        try wrapped.settle(id, as: verdict, with: output, owner: owner)
    }
    func settleEvidence(_ id: DispatchID, expecting generation: Generation,
                        output: RetainedOutput?, containment: Containment,
                        sawEOF: SawEOF, owner: Epoch?) throws -> Durability {
        // The bytes land — every reader sees the evidence — and the device
        // never promised them. That is `installedButNotFlushed`, verbatim.
        let durability = try wrapped.settleEvidence(id, expecting: generation, output: output,
                                                   containment: containment, sawEOF: sawEOF,
                                                   owner: owner)
        guard case let .committed(generation) = durability else { return durability }
        return .installedButNotFlushed(generation, because: "staged: the flush was refused")
    }
    func failSettlement(_ id: DispatchID, expecting generation: Generation,
                        because reason: String, owner: Epoch?) throws -> Durability {
        try wrapped.failSettlement(id, expecting: generation, because: reason, owner: owner)
    }
    func settleCapture(_ id: DispatchID, _ capture: CaptureState,
                       owner: Epoch?) throws -> Durability {
        try wrapped.settleCapture(id, capture, owner: owner)
    }
    func noteStanding(_ id: DispatchID, _ standing: StandingEvidence,
                      owner: Epoch?) throws -> Durability {
        try wrapped.noteStanding(id, standing, owner: owner)
    }
    func noteTeardown(_ id: DispatchID, _ fact: TeardownFact,
                      owner: Epoch?) throws -> Durability {
        try wrapped.noteTeardown(id, fact, owner: owner)
    }
    func amending(_ id: DispatchID, owner: Epoch?,
                  _ decide: (DispatchRecord) throws -> DispatchRecord?) throws -> Durability {
        try wrapped.amending(id, owner: owner, decide)
    }
    func record(_ id: DispatchID) throws -> DispatchRecord? { try wrapped.record(id) }
}

/// Forwards every write to a real store and cannot write the evidence at all —
/// the settlement-fault path.
private final class EvidenceFaultingRecords: DispatchRecords, @unchecked Sendable {
    private let wrapped: FileSystemDispatchRecords

    init(wrapping wrapped: FileSystemDispatchRecords) {
        self.wrapped = wrapped
    }

    func write(_ record: DispatchRecord) throws -> Durability { try wrapped.write(record) }
    func write(_ record: DispatchRecord, owner: Epoch?) throws -> Durability {
        try wrapped.write(record, owner: owner)
    }
    func start(_ id: DispatchID) throws -> Durability { try wrapped.start(id) }
    func start(_ id: DispatchID, owner: Epoch?) throws -> Durability {
        try wrapped.start(id, owner: owner)
    }
    func launching(_ id: DispatchID, owner: Epoch?) throws -> Durability {
        try wrapped.launching(id, owner: owner)
    }
    func spawned(_ id: DispatchID, owner: Epoch?) throws -> Durability {
        try wrapped.spawned(id, owner: owner)
    }
    func settle(_ id: DispatchID, as verdict: Verdict,
                with output: RetainedOutput?) throws -> Durability {
        try wrapped.settle(id, as: verdict, with: output)
    }
    func settle(_ id: DispatchID, as verdict: Verdict, with output: RetainedOutput?,
                owner: Epoch?) throws -> Durability {
        try wrapped.settle(id, as: verdict, with: output, owner: owner)
    }
    func settleEvidence(_ id: DispatchID, expecting generation: Generation,
                        output: RetainedOutput?, containment: Containment,
                        sawEOF: SawEOF, owner: Epoch?) throws -> Durability {
        throw DispatchRecordFault.cannotWrite("staged: the evidence cannot be written")
    }
    func failSettlement(_ id: DispatchID, expecting generation: Generation,
                        because reason: String, owner: Epoch?) throws -> Durability {
        try wrapped.failSettlement(id, expecting: generation, because: reason, owner: owner)
    }
    func settleCapture(_ id: DispatchID, _ capture: CaptureState,
                       owner: Epoch?) throws -> Durability {
        try wrapped.settleCapture(id, capture, owner: owner)
    }
    func noteStanding(_ id: DispatchID, _ standing: StandingEvidence,
                      owner: Epoch?) throws -> Durability {
        try wrapped.noteStanding(id, standing, owner: owner)
    }
    func noteTeardown(_ id: DispatchID, _ fact: TeardownFact,
                      owner: Epoch?) throws -> Durability {
        try wrapped.noteTeardown(id, fact, owner: owner)
    }
    func amending(_ id: DispatchID, owner: Epoch?,
                  _ decide: (DispatchRecord) throws -> DispatchRecord?) throws -> Durability {
        try wrapped.amending(id, owner: owner, decide)
    }
    func record(_ id: DispatchID) throws -> DispatchRecord? { try wrapped.record(id) }
}
