@testable import CoworkKit
import Darwin
import Foundation
import Testing

/// A dispatch records where its request mechanically came from, once, at birth.
///
/// The suite drives `Dispatcher.dispatch` and `Dispatcher.followUp`; it never
/// constructs an origin and never reads the live test runner's process tree.
/// `DispatchOriginREDSeam` documents the exact raw-observation initializer this
/// RED set assumes. Every dispatch call here uses the ordinary product API with
/// no origin argument, so routing names and callers have no route to supply or
/// manufacture attribution.
@Suite
struct DispatchOriginCaptureTests {
    private static let plain = Descriptor(executable: "/bin/cat", arguments: [],
                                          taskDelivery: .stdinRaw)
    private static let continuing = Descriptor(
        executable: "/bin/cat", arguments: [], taskDelivery: .stdinRaw,
        continuationField: "session_id", resumeArguments: ["--resume", "{resume}"])
    private static let modelCLI = Descriptor(
        executable: "/bin/cat", arguments: [], taskDelivery: .stdinRaw,
        modelArguments: ["--model", "{model}"])

    private struct Harness {
        let control: RecordingProcessControl
        let events: RecordingProcessEventSource
        let records: DispatchRecordsSpy
        let registry: Registry
        let dispatcher: Dispatcher

        init(
            table: DispatchOriginProcessTable,
            processID: pid_t = 900,
            environment: [String: String] = [:],
            workingDirectory: String = "/work/project",
            configuration: Configuration = Configuration(
                backends: ["helper": DispatchOriginCaptureTests.plain])
        ) {
            let control = RecordingProcessControl()
            let events = RecordingProcessEventSource()
            let records = DispatchRecordsSpy()
            let registry = Registry(records: records, owner: Epoch.minted())
            self.control = control
            self.events = events
            self.records = records
            self.registry = registry
            dispatcher = Dispatcher(
                configuration: configuration,
                registry: registry,
                control: control,
                events: { [events] in events },
                workspaces: WorkspacesStub(),
                originProcessID: processID,
                readOriginProcess: { [table] in table.read($0) },
                originEnvironment: environment,
                originWorkingDirectory: workingDirectory)
        }
    }

    private static func ordinaryTable(
        processID: pid_t = 900,
        startedAt: ProcessStartTime = ProcessStartTime(seconds: 41, microseconds: 73),
        launcherCommand: String? = "zsh",
        launcherTerminal: String? = "ttys004"
    ) -> DispatchOriginProcessTable {
        DispatchOriginProcessTable([
            // Cowork itself may inherit the terminal. It is not its own
            // launcher: the policy starts from its parent.
            processID: .init(seconds: startedAt.seconds, microseconds: startedAt.microseconds,
                             parentProcessID: 800, command: "cowork", terminal: "ttys999"),
            800: .init(seconds: 30, microseconds: 1, parentProcessID: 700,
                       command: "wrapper", terminal: nil),
            700: .init(seconds: 20, microseconds: 2, parentProcessID: 600,
                       command: launcherCommand, terminal: launcherTerminal),
            600: .init(seconds: 10, microseconds: 3, parentProcessID: 1,
                       command: "login", terminal: "ttys001"),
            1: .init(seconds: 1, microseconds: 0, parentProcessID: 0,
                     command: "launchd", terminal: nil),
        ])
    }

    private func expectOrdinaryOrigin(
        on record: DispatchRecord,
        startedAt: ProcessStartTime = ProcessStartTime(seconds: 41, microseconds: 73),
        launcherCommand: String? = "zsh",
        terminal: String? = "ttys004",
        tmuxPane: String? = "%17",
        workingDirectory: String = "/work/project",
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let origin = try #require(record.origin, sourceLocation: sourceLocation)
        #expect(origin.processID == 900, sourceLocation: sourceLocation)
        #expect(origin.startedAt == startedAt, sourceLocation: sourceLocation)
        #expect(origin.launcherProcessID == 700, sourceLocation: sourceLocation)
        #expect(origin.launcherCommand == launcherCommand, sourceLocation: sourceLocation)
        #expect(origin.terminal == terminal, sourceLocation: sourceLocation)
        #expect(origin.tmuxPane == tmuxPane, sourceLocation: sourceLocation)
        #expect(origin.workingDirectory == workingDirectory, sourceLocation: sourceLocation)
    }

    struct AgentSessionCase: Sendable, CustomTestStringConvertible {
        let name: String
        let environment: [String: String]
        let expectedProviderID: String?
        let expectedNativeSessionID: String?
        var testDescription: String { name }
    }

    private static let agentSessionCases = [
        AgentSessionCase(
            name: "Sidecar's explicit pair wins every fallback",
            environment: [
                "SIDECAR_AGENT_CLIENT": " Sidecar ",
                "SIDECAR_AGENT_SESSION_ID": "  Cafe\u{301}  ",
                "CODEX_SESSION_ID": "codex-fallback",
                "CLAUDE_CODE_SESSION_ID": "claude-fallback",
                "COPILOT_AGENT_SESSION_ID": "copilot-fallback",
            ], expectedProviderID: "Sidecar", expectedNativeSessionID: "café"),
        AgentSessionCase(
            name: "Codex follows the explicit pair",
            environment: ["CODEX_SESSION_ID": "  CODEX-SESSION  "],
            expectedProviderID: "codex", expectedNativeSessionID: "codex-session"),
        AgentSessionCase(
            name: "Claude follows Codex",
            environment: ["CLAUDE_CODE_SESSION_ID": "Claude-Session"],
            expectedProviderID: "claude", expectedNativeSessionID: "claude-session"),
        AgentSessionCase(
            name: "Copilot is the final supported fallback",
            environment: ["COPILOT_AGENT_SESSION_ID": "Copilot-Session"],
            expectedProviderID: "copilot", expectedNativeSessionID: "copilot-session"),
        AgentSessionCase(
            name: "a plain shell observes no agent session",
            environment: [:], expectedProviderID: nil, expectedNativeSessionID: nil),
        AgentSessionCase(
            name: "a provider without a Sidecar session is no identity",
            environment: ["SIDECAR_AGENT_CLIENT": "sidecar"],
            expectedProviderID: nil, expectedNativeSessionID: nil),
        AgentSessionCase(
            name: "a Sidecar session without a provider is no identity",
            environment: ["SIDECAR_AGENT_SESSION_ID": "session-only"],
            expectedProviderID: nil, expectedNativeSessionID: nil),
        AgentSessionCase(
            name: "a whitespace provider is not concrete",
            environment: [
                "SIDECAR_AGENT_CLIENT": " \t ",
                "SIDECAR_AGENT_SESSION_ID": "session",
            ], expectedProviderID: nil, expectedNativeSessionID: nil),
        AgentSessionCase(
            name: "CODEX_THREAD_ID is deliberately not an alias",
            environment: ["CODEX_THREAD_ID": "not-a-session"],
            expectedProviderID: nil, expectedNativeSessionID: nil),
        AgentSessionCase(
            name: "an invalid session records no fabricated fallback",
            environment: ["CODEX_SESSION_ID": "session:main"],
            expectedProviderID: nil, expectedNativeSessionID: nil),
        AgentSessionCase(
            name: "a control scalar records no agent session",
            environment: ["CODEX_SESSION_ID": "session\u{0007}"],
            expectedProviderID: nil, expectedNativeSessionID: nil),
        AgentSessionCase(
            name: "a session longer than Sidecar's ceiling records nothing",
            environment: ["CODEX_SESSION_ID": String(repeating: "a", count: 65)],
            expectedProviderID: nil, expectedNativeSessionID: nil),
    ]

    private func expectOriginFrozen(
        from born: DispatchRecord,
        through rewrites: [(name: String, before: DispatchRecord, after: DispatchRecord)],
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        for rewrite in rewrites {
            #expect(rewrite.after != rewrite.before,
                    "fixture did not enter the valid state for \(rewrite.name)",
                    sourceLocation: sourceLocation)
        }
        let origin = try #require(born.origin, sourceLocation: sourceLocation)
        for rewrite in rewrites {
            #expect(rewrite.after.origin == origin,
                    "\(rewrite.name) replaced or re-observed the birth origin",
                    sourceLocation: sourceLocation)
        }
    }

    @Test func `ordinary dispatch captures origin with no dispatch argument`() async throws {
        let table = Self.ordinaryTable()
        let harness = Harness(table: table, environment: ["TMUX_PANE": "%17"])

        let id = try await harness.dispatcher.dispatch(
            task: "trace the regression", backend: "helper", workspace: .unconfined)
        let written = try #require(harness.records.writes.first { $0.id == id })

        try expectOrdinaryOrigin(on: written)
        #expect(table.readProcessIDs == [900, 800, 700],
                "capture stops at the nearest tty-owning ancestor")
    }

    @Test(arguments: agentSessionCases)
    func `agent session capture follows the approved environment ladder`(
        _ sample: AgentSessionCase
    ) async throws {
        let harness = Harness(table: Self.ordinaryTable(), environment: sample.environment)

        let id = try await harness.dispatcher.dispatch(
            task: "capture the accepting agent session", backend: "helper", workspace: .unconfined)
        let origin = try #require(harness.records.writes.first { $0.id == id }?.origin)

        #expect(origin.agentSession?.providerID == sample.expectedProviderID)
        #expect(origin.agentSession?.nativeSessionID == sample.expectedNativeSessionID)
    }

    @Test func `the nearest tty owning ancestor wins over its tty less child and older parent`()
        async throws
    {
        let table = Self.ordinaryTable()
        let harness = Harness(table: table, environment: ["TMUX_PANE": "%17"])

        _ = try await harness.dispatcher.dispatch(
            task: "locate the launcher", backend: "helper", workspace: .unconfined)
        let written = try #require(harness.records.writes.first)

        try expectOrdinaryOrigin(on: written)
        #expect(written.origin?.launcherProcessID != 800,
                "an immediate tty-less wrapper is not a launcher")
        #expect(written.origin?.launcherProcessID != 600,
                "the walk stops before an older tty-owning ancestor")
    }

    @Test func `no tty owning ancestor leaves launcher facts absent and still dispatches`() async
        throws
    {
        let table = DispatchOriginProcessTable([
            900: .init(seconds: 41, microseconds: 73, parentProcessID: 800,
                       command: "cowork", terminal: nil),
            800: .init(seconds: 30, microseconds: 1, parentProcessID: 1,
                       command: "wrapper", terminal: nil),
            1: .init(seconds: 1, microseconds: 0, parentProcessID: 0,
                     command: "launchd", terminal: nil),
        ])
        let harness = Harness(table: table)

        let id = try await harness.dispatcher.dispatch(
            task: "work without a terminal", backend: "helper", workspace: .unconfined)
        let origin = try #require(harness.records.writes.first { $0.id == id }?.origin)

        #expect(origin.processID == 900)
        #expect(origin.startedAt == ProcessStartTime(seconds: 41, microseconds: 73))
        #expect(origin.launcherProcessID == nil)
        #expect(origin.launcherCommand == nil)
        #expect(origin.terminal == nil)
    }

    @Test func `an unreadable ancestor stops the walk without guessing an older launcher`() async
        throws
    {
        let table = DispatchOriginProcessTable([
            900: .init(seconds: 41, microseconds: 73, parentProcessID: 800,
                       command: "cowork", terminal: nil),
            // pid 800 vanished between observing cowork and walking its parent.
            // A tempting but dishonest older tty row remains in the table.
            700: .init(seconds: 20, microseconds: 2, parentProcessID: 1,
                       command: "zsh", terminal: "ttys006"),
        ])
        let harness = Harness(table: table)

        let id = try await harness.dispatcher.dispatch(
            task: "survive an observation race", backend: "helper", workspace: .unconfined)
        let origin = try #require(harness.records.writes.first { $0.id == id }?.origin)

        #expect(table.readProcessIDs == [900, 800])
        #expect(origin.launcherProcessID == nil)
        #expect(origin.launcherCommand == nil)
        #expect(origin.terminal == nil,
                "a missing row ends the evidence chain; cowork does not skip or guess")
    }

    @Test func `the ancestor walk stops at pid one even when its parent looks useful`() async throws {
        let table = DispatchOriginProcessTable([
            900: .init(seconds: 41, microseconds: 73, parentProcessID: 1,
                       command: "cowork", terminal: nil),
            1: .init(seconds: 1, microseconds: 0, parentProcessID: 999,
                     command: "launchd", terminal: nil),
            999: .init(seconds: 90, microseconds: 0, parentProcessID: 1,
                       command: "impossible-launcher", terminal: "ttys099"),
        ])
        let harness = Harness(table: table)

        _ = try await harness.dispatcher.dispatch(
            task: "stop at init", backend: "helper", workspace: .unconfined)
        let origin = try #require(harness.records.writes.first?.origin)

        #expect(table.readProcessIDs == [900, 1])
        #expect(origin.launcherProcessID == nil,
                "pid 1 is the root, not a bridge to a fabricated ancestor")
    }

    @Test func `the ancestor walk visits each pid once when the table contains a cycle`() async
        throws
    {
        // A repeated read vanishes so a broken implementation returns instead
        // of hanging the test process. The read ledger still exposes the retry.
        let table = DispatchOriginProcessTable([
            900: .init(seconds: 41, microseconds: 73, parentProcessID: 800,
                       command: "cowork", terminal: nil),
            800: .init(seconds: 30, microseconds: 1, parentProcessID: 700,
                       command: "wrapper-a", terminal: nil),
            700: .init(seconds: 20, microseconds: 2, parentProcessID: 800,
                       command: "wrapper-b", terminal: nil),
        ], vanishOnSecondRead: true)
        let harness = Harness(table: table)

        _ = try await harness.dispatcher.dispatch(
            task: "survive a corrupt process table", backend: "helper", workspace: .unconfined)
        let origin = try #require(harness.records.writes.first?.origin)

        #expect(table.readProcessIDs == [900, 800, 700],
                "cycle detection happens before a repeated process-table read")
        #expect(origin.launcherProcessID == nil)
    }

    struct ProcessIdentityCase: Sendable, CustomTestStringConvertible {
        let name: String
        let processID: pid_t
        let startedAt: ProcessStartTime
        let matchesBaseline: Bool
        var testDescription: String { name }
    }

    private static let processIdentityCases = [
        ProcessIdentityCase(
            name: "same pid and exact start pair", processID: 900,
            startedAt: ProcessStartTime(seconds: 41, microseconds: 73), matchesBaseline: true),
        ProcessIdentityCase(
            name: "same pid but seconds differ", processID: 900,
            startedAt: ProcessStartTime(seconds: 42, microseconds: 73), matchesBaseline: false),
        ProcessIdentityCase(
            name: "same pid but microseconds differ", processID: 900,
            startedAt: ProcessStartTime(seconds: 41, microseconds: 74), matchesBaseline: false),
        ProcessIdentityCase(
            name: "different pid with the same start pair", processID: 901,
            startedAt: ProcessStartTime(seconds: 41, microseconds: 73), matchesBaseline: false),
    ]

    @Test(arguments: processIdentityCases)
    func `process identity is the pid and exact kernel start pair`(_ sample: ProcessIdentityCase)
        async throws
    {
        let baseline = Harness(table: Self.ordinaryTable(), environment: ["TMUX_PANE": "%17"])
        let candidate = Harness(
            table: Self.ordinaryTable(processID: sample.processID, startedAt: sample.startedAt),
            processID: sample.processID, environment: ["TMUX_PANE": "%17"])

        _ = try await baseline.dispatcher.dispatch(
            task: "baseline identity", backend: "helper", workspace: .unconfined)
        _ = try await candidate.dispatcher.dispatch(
            task: "candidate identity", backend: "helper", workspace: .unconfined)
        let first = try #require(baseline.records.writes.first?.origin)
        let second = try #require(candidate.records.writes.first?.origin)

        #expect((first.processID == second.processID
                 && first.startedAt == second.startedAt) == sample.matchesBaseline)
        #expect((first == second) == sample.matchesBaseline,
                "both pid and the unrounded seconds/microseconds pair define identity")
    }

    @Test func `recycled pid dispatches are distinguished by their written start times`() async
        throws
    {
        let firstStart = ProcessStartTime(seconds: 41, microseconds: 73)
        let recycledStart = ProcessStartTime(seconds: 91, microseconds: 17)
        let firstDispatch = Harness(
            table: Self.ordinaryTable(processID: 900, startedAt: firstStart))
        let recycledDispatch = Harness(
            table: Self.ordinaryTable(processID: 900, startedAt: recycledStart))

        let firstID = try await firstDispatch.dispatcher.dispatch(
            task: "work before pid reuse", backend: "helper", workspace: .unconfined)
        let recycledID = try await recycledDispatch.dispatcher.dispatch(
            task: "work after pid reuse", backend: "helper", workspace: .unconfined)
        let first = try #require(
            firstDispatch.records.writes.first { $0.id == firstID }?.origin)
        let recycled = try #require(
            recycledDispatch.records.writes.first { $0.id == recycledID }?.origin)

        let pidOnlyComparisonMatches = first.processID == recycled.processID
        let completeIdentityComparisonMatches = pidOnlyComparisonMatches
            && first.startedAt == recycled.startedAt
        #expect(pidOnlyComparisonMatches,
                "a pid-only consumer sees the recycled process as the same process")
        #expect(!completeIdentityComparisonMatches,
                "the exact (processID, startedAt) pair distinguishes pid reuse")
        #expect(first != recycled,
                "two written origins with one recycled pid are not equal")
    }

    @Test func `origin stays frozen through all four conversation rewrites`() async throws {
        let harness = Harness(table: Self.ordinaryTable(), environment: ["TMUX_PANE": "%17"])
        _ = try await harness.dispatcher.dispatch(
            task: "conversational work", backend: "helper", workspace: .unconfined)
        let born = try #require(harness.records.writes.first)
        let withSession = born.carrying(session: LiveSession(driver: .coworkSessionV1))
        let awaiting = withSession.awaitingInput(after: 1)
        let running = awaiting.running(turn: 2)
        let transferred = running.transferring(.complete)
        let forgotten = running.forgettingAnUnsettledTransfer()

        try expectOriginFrozen(from: born, through: [
            ("awaitingInput", withSession, awaiting),
            ("running(turn:)", awaiting, running),
            ("transferring", running, transferred),
            ("forgettingAnUnsettledTransfer", running, forgotten),
        ])
    }

    @Test func `origin stays frozen through all nine evidence and decoder rewrites`() async throws {
        let harness = Harness(table: Self.ordinaryTable(), environment: ["TMUX_PANE": "%17"])
        _ = try await harness.dispatcher.dispatch(
            task: "evidence rich work", backend: "helper", workspace: .unconfined)
        let born = try #require(harness.records.writes.first)
        let standing = StandingEvidence(prose: "keep this rule", requestedBytes: 14)
        let standingSeed = born.carrying(standing: standing)
        let standingCarried = standingSeed.standingCarried(nil, offeredAs: .argv)
        let standingCleaned = standingCarried.standingCleanedUp(.removed)
        let continuation = ContinuationEvidence(
            fingerprint: ContinuationFingerprint.measuring(
                "helper", Self.continuing,
                committing: await harness.registry.continuationCommitment()))
        let withoutCapture = born.carrying(capture: nil)
        let withUsage = born.carrying(usage: UsageEvidence(
            source: .endpointUsageObject, promptTokens: 3))
        let captured = born.capturing(.sealed(generation: "origin-freeze"))
        let withContinuation = born.carrying(continuation: continuation)
        let withRoute = born.carrying(route: .provider(name: "provider", model: "model"))
        let withSession = born.carrying(session: LiveSession(driver: .coworkSessionV1))

        try expectOriginFrozen(from: born, through: [
            ("carrying(capture:)", born, withoutCapture),
            ("carrying(usage:)", born, withUsage),
            ("capturing", born, captured),
            ("carrying(standing:)", born, standingSeed),
            ("standingCarried", standingSeed, standingCarried),
            ("standingCleanedUp", standingCarried, standingCleaned),
            ("carrying(continuation:)", born, withContinuation),
            ("carrying(route:)", born, withRoute),
            ("carrying(session:)", born, withSession),
        ])
    }

    @Test func `origin stays frozen through all fourteen lifecycle and durability rewrites`() async
        throws
    {
        let harness = Harness(table: Self.ordinaryTable(), environment: ["TMUX_PANE": "%17"])
        _ = try await harness.dispatcher.dispatch(
            task: "long lived work", backend: "helper", workspace: .unconfined)
        let born = try #require(harness.records.writes.first)
        let succeeded = Verdict(state: .succeeded, strength: .exitCodeOnly)
        let output = RetainedOutput(standardOutput: Transcript(text: "done"))
        let launching = born.launching()
        let spawned = launching.spawned()
        let started = born.started()
        let settled = started.settled(as: succeeded)
        let installed = settled.installed(as: Generation(value: 91))
        let evidenceSettled = settled.settling(output, containment: .clean, sawEOF: .yes)
        let failedSettlement = settled.settlementFailed()
        let unprovenSettlement = settled.settlementUnproven()
        let restored = settled.restored(state: .queued)
        let identified = born.identified(as: DispatchID())
        let owned = born.owned(by: Epoch.minted())
        let teardown = TeardownFact(hook: nil, reclaim: nil)
        let notedTeardown = born.notingTeardown(teardown)
        let restoredTeardown = born.carrying(everSpawned: true, teardownFact: teardown)
        let restoredDurability = born.carrying(
            generation: Generation(value: 92), containment: .clean, sawEOF: .yes,
            settlement: .complete, owner: Epoch.minted())

        try expectOriginFrozen(from: born, through: [
            ("launching", born, launching),
            ("started", born, started),
            ("spawned", launching, spawned),
            ("settled", started, settled),
            ("installed", settled, installed),
            ("settling", settled, evidenceSettled),
            ("settlementFailed", settled, failedSettlement),
            ("settlementUnproven", settled, unprovenSettlement),
            ("restored(state:)", settled, restored),
            ("identified", born, identified),
            ("owned", born, owned),
            ("notingTeardown", born, notedTeardown),
            ("carrying(everSpawned:teardownFact:)", born, restoredTeardown),
            ("carrying(generation:containment:sawEOF:settlement:owner:)",
             born, restoredDurability),
        ])
    }

    struct TmuxCase: Sendable, CustomTestStringConvertible {
        let name: String
        let environment: [String: String]
        let expected: String?
        var testDescription: String { name }
    }

    private static let tmuxCases = [
        TmuxCase(name: "absent", environment: [:], expected: nil),
        TmuxCase(name: "empty", environment: ["TMUX_PANE": ""], expected: nil),
        TmuxCase(name: "present", environment: ["TMUX_PANE": "%42"], expected: "%42"),
        TmuxCase(name: "nonempty whitespace", environment: ["TMUX_PANE": " "], expected: " "),
    ]

    @Test(arguments: tmuxCases)
    func `TMUX_PANE is kept exactly only when nonempty`(_ sample: TmuxCase) async throws {
        let harness = Harness(table: Self.ordinaryTable(), environment: sample.environment)

        _ = try await harness.dispatcher.dispatch(
            task: "observe tmux", backend: "helper", workspace: .unconfined)
        let origin = try #require(harness.records.writes.first?.origin)

        #expect(origin.tmuxPane == sample.expected)
    }

    @Test func `the recorded working directory is the injected absolute path`() async throws {
        let absolute = "/Volumes/worktrees/cowork-origin"
        let harness = Harness(table: Self.ordinaryTable(), workingDirectory: absolute)

        _ = try await harness.dispatcher.dispatch(
            task: "remember the directory", backend: "helper", workspace: .unconfined)
        let origin = try #require(harness.records.writes.first?.origin)

        #expect(origin.workingDirectory == absolute)
        #expect(origin.workingDirectory.hasPrefix("/"),
                "a consumer never has to resolve origin against its own directory")
    }

    struct RouteCase: Sendable, CustomTestStringConvertible {
        let name: String
        let backend: String
        var testDescription: String { name }
    }

    private static let routeCases = [
        RouteCase(name: "plain CLI row", backend: "plain"),
        RouteCase(name: "exact CLI row with provider-looking name", backend: "provider/model"),
        RouteCase(name: "model-aware CLI row", backend: "runner/model"),
        RouteCase(name: "endpoint route", backend: "endpoint/model"),
    ]

    @Test(arguments: routeCases)
    func `every backend route receives the identical raw observation`(_ sample: RouteCase) async
        throws
    {
        let configuration = Configuration(
            backends: [
                "plain": Self.plain,
                "provider/model": Self.plain,
                "runner": Self.modelCLI,
            ],
            providers: [
                // Loopback port 1 is the repository's existing no-provider
                // fixture. Admission and the durable record precede its fault.
                "provider": Provider(baseURL: "http://127.0.0.1:1"),
                "endpoint": Provider(baseURL: "http://127.0.0.1:1"),
            ])
        let harness = Harness(table: Self.ordinaryTable(), environment: ["TMUX_PANE": "%17"],
                              configuration: configuration)

        let id = try await harness.dispatcher.dispatch(
            task: "same observation", backend: sample.backend, workspace: .unconfined)
        let written = try #require(harness.records.writes.first { $0.id == id })

        try expectOrdinaryOrigin(on: written)
    }

    /// A follow-up is a new dispatch, so it records the resuming caller's origin;
    /// inheriting the predecessor's origin would misattribute the new launch.
    @Test func `follow up captures the resuming process and never inherits its predecessor`() async
        throws
    {
        let configuration = Configuration(backends: ["helper": Self.continuing])
        let predecessorTable = Self.ordinaryTable()
        let predecessor = Harness(table: predecessorTable, environment: ["TMUX_PANE": "%OLD"],
                                  workingDirectory: "/work/original",
                                  configuration: configuration)

        let predecessorID = try await predecessor.dispatcher.dispatch(
            task: "first turn", backend: "helper", workspace: .unconfined)
        // The store transition is synchronous prior art for follow-up fixtures:
        // it makes a terminal, handle-bearing predecessor without a deadline,
        // sleep, live-process exit, or event-source race.
        _ = try predecessor.records.settle(
            predecessorID, as: Verdict(state: .succeeded, strength: .exitCodeOnly),
            with: RetainedOutput(standardOutput: Transcript(
                text: #"{"session_id":"H-ORIGIN","text":"done"}"#)))

        let resumingTable = DispatchOriginProcessTable([
            901: .init(seconds: 51, microseconds: 83, parentProcessID: 801,
                       command: "cowork", terminal: nil),
            801: .init(seconds: 31, microseconds: 2, parentProcessID: 701,
                       command: "resuming wrapper", terminal: nil),
            701: .init(seconds: 21, microseconds: 3, parentProcessID: 1,
                       command: "fish", terminal: "ttys008"),
        ])
        let resuming = Dispatcher(
            configuration: configuration,
            registry: predecessor.registry,
            control: predecessor.control,
            events: { [events = predecessor.events] in events },
            workspaces: WorkspacesStub(),
            originProcessID: 901,
            readOriginProcess: { [resumingTable] in resumingTable.read($0) },
            originEnvironment: ["TMUX_PANE": "%NEW"],
            originWorkingDirectory: "/work/resuming")

        let resumedID = try await resuming.followUp(predecessorID.value, task: "second turn")
        let first = try #require(predecessor.records.writes.first { $0.id == predecessorID }?.origin)
        let resumed = try #require(predecessor.records.writes.first { $0.id == resumedID }?.origin)

        #expect(first.processID == 900 && first.tmuxPane == "%OLD")
        #expect(resumed.processID == 901)
        #expect(resumed.startedAt == ProcessStartTime(seconds: 51, microseconds: 83))
        #expect(resumed.launcherProcessID == 701)
        #expect(resumed.launcherCommand == "fish")
        #expect(resumed.terminal == "ttys008")
        #expect(resumed.tmuxPane == "%NEW")
        #expect(resumed.workingDirectory == "/work/resuming")
        #expect(resumed != first,
                "follow_up is a new dispatch observed from the process resuming it")
    }

    @Test func `an unreadable cowork process yields no invented origin and does not refuse work`()
        async throws
    {
        let table = DispatchOriginProcessTable([:])
        let harness = Harness(table: table, processID: 404)

        let id = try await harness.dispatcher.dispatch(
            task: "keep working honestly", backend: "helper", workspace: .unconfined)
        let written = try #require(harness.records.writes.first { $0.id == id })

        #expect(written.origin == nil,
                "an optional observation stays absent when the kernel row cannot be read")
        #expect(table.readProcessIDs == [404])
    }
}
