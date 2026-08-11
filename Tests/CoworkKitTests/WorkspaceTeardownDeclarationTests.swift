@testable import CoworkKit
import Foundation
import Testing

/// The declaration gate (ADR 027 clauses 3 and 4): every malformed teardown is
/// refused BY NAME before any side effect — before a directory exists, before
/// a record is written, before anything is spawned. Losing the refusal to a
/// later stage would leave a directory whose teardown can never run, wearing a
/// declaration that looks honoured.
///
/// The declaration is ONE object — the command and its optional `on` list — on
/// the workspace-union precedent: an endings list with nothing to govern is
/// unrepresentable rather than refused, so no test here stages that shape.
@Suite
struct WorkspaceTeardownDeclarationTests {
    private static let deletionCanary = URL(fileURLWithPath: "/tmp/cowork-must-not-exist")

    /// One CLI backend that takes its task on stdin — the smallest real row.
    private static let helper = Descriptor(executable: "/bin/cat", arguments: [],
                                           taskDelivery: .stdinRaw)
    private static let configuration = Configuration(backends: ["helper": helper])

    private let stage: URL
    private let rootURL: URL
    private let root: WorkspaceRoot
    private let control = RecordingProcessControl()
    private let events = RecordingProcessEventSource()
    private let records = DispatchRecordsSpy()
    private let registry: Registry
    private let dispatcher: Dispatcher

    init() throws {
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        stage = FileManager.default.temporaryDirectory
            .appendingPathComponent("teardown-declaration-\(UUID().uuidString)")
        rootURL = stage.appendingPathComponent("root", isDirectory: true)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        root = try WorkspaceRoot(at: rootURL)
        registry = Registry(records: records, owner: Epoch.minted())
        dispatcher = Dispatcher(configuration: Self.configuration, registry: registry,
                                control: control, events: { [events] in events },
                                workspaces: FileSystemWorkspaces(), workspaceRoot: root)
    }

    /// Attempt one dispatch and answer with its refusal, or `nil` when it was
    /// let through. A dispatch that was unexpectedly admitted is ended rather
    /// than leaked, so a red gate does not strand fake workers across a suite.
    private func refusal(workspace: Workspace = .provisioned,
                         declaring teardown: TeardownRequest?)
        async -> Dispatcher.Failure.Refusal? {
        do {
            let id = try await dispatcher.dispatch(task: "work", backend: "helper",
                                                   workspace: workspace, teardown: teardown)
            for identifier in control.spawnedIdentifiers {
                control.markExited(identifier, status: 0)
            }
            events.release()
            _ = await registry.wait(id, for: .seconds(5))
            return nil
        } catch {
            guard case let .refused(refusal) = error else { return nil }
            return refusal
        }
    }

    /// The whole point of the gate's position: nothing happened.
    private func expectNoSideEffects(_ location: SourceLocation = #_sourceLocation) throws {
        #expect(records.records.isEmpty,
                "a refused declaration must not mint a record", sourceLocation: location)
        #expect(control.calls.isEmpty,
                "a refused declaration must not reach a spawn", sourceLocation: location)
        #expect(try FileManager.default.contentsOfDirectory(atPath: rootURL.path).sorted()
                    == ["quarantine", "reclaiming"],
                "a refused declaration must leave no directory and no provision record",
                sourceLocation: location)
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path),
                sourceLocation: location)
    }

    // MARK: The refusal matrix, each by name and each before any side effect

    /// Every malformed declaration beside a provisioned workspace, paired with
    /// the one refusal it must produce.
    private static let malformed: [(TeardownRequest, Dispatcher.Failure.Refusal)] = [
        // An empty command: nothing to run.
        (TeardownRequest(command: []), .teardownCommandEmpty),
        // A relative first element: the hook runs from cowork's own directory
        // long after the dispatch, so this would resolve against a directory
        // nobody chose.
        (TeardownRequest(command: ["true"]),
         .teardownExecutableNotAbsolute(argument: "true")),
        // The set is widen-only: succeeded is the floor.
        (TeardownRequest(command: ["/usr/bin/true"], on: ["failed"]),
         .teardownEndingsMustIncludeSucceeded),
        // Non-terminal names, awaiting_input first among them — a live worker
        // between turns is never an ending (ADR 018 clause 1).
        (TeardownRequest(command: ["/usr/bin/true"], on: ["succeeded", "awaiting_input"]),
         .teardownEndingNotTerminal(named: "awaiting_input")),
        (TeardownRequest(command: ["/usr/bin/true"], on: ["succeeded", "running"]),
         .teardownEndingNotTerminal(named: "running")),
        (TeardownRequest(command: ["/usr/bin/true"], on: ["succeeded", "queued"]),
         .teardownEndingNotTerminal(named: "queued")),
        (TeardownRequest(command: ["/usr/bin/true"], on: ["succeeded", "launching"]),
         .teardownEndingNotTerminal(named: "launching")),
        // Unknown names are refused, never skipped — a silently dropped name
        // is a policy the caller believes is in force and is not. The raw
        // values are exact: a case variant is not a state.
        (TeardownRequest(command: ["/usr/bin/true"], on: ["succeeded", "success"]),
         .teardownEndingUnknown(named: "success")),
        (TeardownRequest(command: ["/usr/bin/true"], on: ["succeeded", "FAILED"]),
         .teardownEndingUnknown(named: "FAILED")),
        (TeardownRequest(command: ["/usr/bin/true"], on: ["succeeded", "timed-out"]),
         .teardownEndingUnknown(named: "timed-out")),
        // Duplicates are refused, never de-duplicated.
        (TeardownRequest(command: ["/usr/bin/true"], on: ["succeeded", "succeeded"]),
         .teardownEndingDuplicated(named: "succeeded")),
        (TeardownRequest(command: ["/usr/bin/true"], on: ["succeeded", "failed", "failed"]),
         .teardownEndingDuplicated(named: "failed")),
        // {workspace} substitutes whole-element only; an entangled element
        // would reach the hook verbatim.
        (TeardownRequest(command: ["/bin/rm", "-rf", "prefix{workspace}"]),
         .teardownArgumentEntanglesWorkspace(argument: "prefix{workspace}")),
        (TeardownRequest(command: ["/bin/rm", "-rf", "{workspace}/sub"]),
         .teardownArgumentEntanglesWorkspace(argument: "{workspace}/sub")),
        (TeardownRequest(command: ["/bin/rm", "-rf", "a {workspace} b"]),
         .teardownArgumentEntanglesWorkspace(argument: "a {workspace} b")),
        // A NUL truncates a C string, and a truncated argument is a different
        // command — the same wall dispatch's own arguments hit
        // (Dispatcher.swift, the follow_up NUL precedent).
        (TeardownRequest(command: ["/bin/echo", "a\u{0}b"]), .unrepresentableArgument),
        (TeardownRequest(command: ["/usr/bin/true"], on: ["succeeded", "fail\u{0}ed"]),
         .unrepresentableArgument),
    ]

    @Test(arguments: malformed)
    func `a malformed declaration is refused by name before any side effect`(
        request: TeardownRequest, expected: Dispatcher.Failure.Refusal
    ) async throws {
        let refused = await refusal(declaring: request)
        #expect(refused == expected,
                "expected \(expected), got \(String(describing: refused))")
        try expectNoSideEffects()
    }

    @Test func `a declaration without a provisioned workspace is refused by name`() async throws {
        // Only a directory cowork created is cowork's to remove (ADR 027
        // clause 1). Both non-provisioned branches of the workspace union are
        // refused the same way — a caller grant is never torn down, and an
        // unconfined dispatch has no directory at all.
        let unconfined = await refusal(workspace: .unconfined,
                                       declaring: TeardownRequest(command: ["/usr/bin/true"]))
        #expect(unconfined == .teardownNeedsProvisionedWorkspace)

        let grantedPath = stage.appendingPathComponent("caller-grant", isDirectory: true)
        try FileManager.default.createDirectory(at: grantedPath,
                                                withIntermediateDirectories: false)
        let granted = await refusal(workspace: .granted(path: grantedPath.path),
                                    declaring: TeardownRequest(command: ["/usr/bin/true"]))
        #expect(granted == .teardownNeedsProvisionedWorkspace)

        #expect(records.records.isEmpty)
        #expect(control.calls.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    // MARK: R1 — a torn-down predecessor cannot be followed up

    @Test func `follow_up is refused by name after a torn-down predecessor`() async throws {
        // Every fact this refusal reads is birth- or terminal-frozen:
        // provisioned, the declared argv, the recorded set, the ending. There
        // is no race with the reclaim and no filesystem consulted — a
        // follow-up into a directory that is going is refused whether or not
        // it is gone yet. Pinned against a record with NO continuation
        // handle, so the case winning here proves it fires ahead of the
        // handle refusals rather than beneath them.
        let record = DispatchRecord(
            id: DispatchID(), backend: "helper", task: "earlier work",
            workspace: ResolvedWorkspace(path: "/tmp/torn-down",
                                         identity: FileIdentity(device: 1, inode: 2)),
            provisioned: true,
            teardown: TeardownDeclaration(argv: ["/usr/bin/true"]))
        _ = try records.write(record)
        _ = try records.start(record.id)
        _ = try records.settle(record.id,
                               as: Verdict(state: .succeeded, strength: .exitCodeOnly),
                               with: RetainedOutput(standardOutput: Transcript(text: "done")))

        await #expect(throws: Dispatcher.Failure
            .refused(.predecessorTornDown(record.id.value))) {
            _ = try await dispatcher.followUp(record.id.value, task: "more work")
        }
    }

    @Test func `an ending outside the set leaves the predecessor followable`() async throws {
        // The refusal reads the RECORDED set, not the declaration's presence:
        // a declared dispatch that ended `failed` under the default set keeps
        // its directory, and a follow-up into it is the ordinary
        // inherited-workspace path. The refusal it does hit is about the
        // missing handle — never about teardown.
        let record = DispatchRecord(
            id: DispatchID(), backend: "helper", task: "earlier work",
            workspace: ResolvedWorkspace(path: "/tmp/kept",
                                         identity: FileIdentity(device: 1, inode: 2)),
            provisioned: true,
            teardown: TeardownDeclaration(argv: ["/usr/bin/true"]))
        _ = try records.write(record)
        _ = try records.start(record.id)
        _ = try records.settle(record.id,
                               as: Verdict(state: .failed, diagnostics: ["cli.exit", "exit=3"],
                                           strength: .exitCodeOnly),
                               with: RetainedOutput(standardOutput: Transcript(text: "no")))

        await #expect(throws: Dispatcher.Failure
            .refused(.noContinuationHandle(record.id.value, backend: "helper"))) {
            _ = try await dispatcher.followUp(record.id.value, task: "more work")
        }
    }

    @Test func `an undeclared predecessor is never refused as torn down`() async throws {
        // GUARD — green now, and it must stay green: the R1 refusal must not
        // overreach onto the opt-out world, where a succeeded predecessor's
        // directory survives and follow-up remains the caller's right.
        let record = DispatchRecord(
            id: DispatchID(), backend: "helper", task: "earlier work",
            workspace: ResolvedWorkspace(path: "/tmp/undeclared",
                                         identity: FileIdentity(device: 1, inode: 2)),
            provisioned: true)
        _ = try records.write(record)
        _ = try records.start(record.id)
        _ = try records.settle(record.id,
                               as: Verdict(state: .succeeded, strength: .exitCodeOnly),
                               with: RetainedOutput(standardOutput: Transcript(text: "done")))

        await #expect(throws: Dispatcher.Failure
            .refused(.noContinuationHandle(record.id.value, backend: "helper"))) {
            _ = try await dispatcher.followUp(record.id.value, task: "more work")
        }
    }

    // MARK: R2 — a caller grant cannot reach under cowork's root

    @Test func `a caller grant under cowork's workspace root is refused by name`() async throws {
        // The paired half of R1's class: cowork reclaims inside this root, so
        // a caller-granted directory in there is either a collision with a
        // name cowork owns or a directory a reclaim may one day remove. The
        // class is closed at dispatch, before the grant is opened.
        let intruder = rootURL.appendingPathComponent("adopted-by-a-caller", isDirectory: true)
        try FileManager.default.createDirectory(at: intruder,
                                                withIntermediateDirectories: false)

        do {
            let id = try await dispatcher.dispatch(task: "work", backend: "helper",
                                                   workspace: .granted(path: intruder.path))
            Issue.record("a grant under cowork's root was admitted as \(id.value)")
            for identifier in control.spawnedIdentifiers {
                control.markExited(identifier, status: 0)
            }
            events.release()
            _ = await registry.wait(id, for: .seconds(5))
        } catch {
            guard case .refused(.grantUnderCoworkRoot) = error else {
                Issue.record("refused, but not by the R2 name: \(error)")
                return
            }
        }
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    // MARK: What the gate lets through (arrival-green guard)

    @Test func `a well-formed declaration dispatches`() async throws {
        // GUARD — green from the skeleton onward. The gate refuses exactly
        // what it names and nothing more: a whole-element {workspace} token
        // and a validly widened set are the shapes the feature exists for.
        let request = TeardownRequest(command: ["/usr/bin/true", "{workspace}"],
                                      on: ["succeeded", "failed", "cancelled"])
        let refused = await refusal(declaring: request)
        #expect(refused == nil,
                "a well-formed declaration was refused: \(String(describing: refused))")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }
}
