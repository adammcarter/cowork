@testable import CoworkKit
import Foundation
import Testing

/// COWORK'S OWN EVENTS, AND THE RULE THAT NOTHING ELSE MAY RIDE ON THEM.
///
/// Cowork handles three kinds of text it did not write — a credential it
/// resolved, prose a caller sent, and bytes a worker printed — and a log is a
/// sink like any other. The design answer is not care at the call site: it is
/// that `DiagnosticEvent` has no `String` payload at all, so there is nowhere
/// for any of the three to be put. These arms measure that as a property rather
/// than trusting it.
///
/// **The severity table is written out here rather than read from the build.** A
/// suite that asked `DiagnosticLevel` for its own ordering and then checked the
/// gate against that ordering would pass for any ordering at all, including a
/// reversed one — and a reversed one is a server that sends debug to a client
/// that asked for errors only.
@Suite
struct CoworkSaysWhatItIsDoingAndNeverWhatItWasToldTests {
    /// The eight levels, least serious first. THE CONTRACT, spelled out.
    private static let severities: [DiagnosticLevel] = [
        .debug, .info, .notice, .warning, .error, .critical, .alert, .emergency,
    ]

    private let root: URL

    init() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("diagnostics-\(UUID().uuidString)")
    }

    private func registry() throws -> (Registry, Recorder) {
        let recorder = Recorder()
        let registry = Registry(records: try FileSystemDispatchRecords(root: root),
                                owner: Epoch(value: "epoch-diagnostics"))
        return (registry, recorder)
    }

    // MARK: The client's floor

    @Test(arguments: CoworkSaysWhatItIsDoingAndNeverWhatItWasToldTests.severities)
    func `a level set by the client admits it and everything above it`(
        _ minimum: DiagnosticLevel
    ) {
        let gate = DiagnosticGate()
        gate.set(minimum)
        let floor = Self.severities.firstIndex(of: minimum)!

        for (position, level) in Self.severities.enumerated() {
            let expected = position >= floor
            #expect(gate.admits(level) == expected, """
            with the client's floor at \(minimum.rawValue), \(level.rawValue) should \
            \(expected ? "be sent" : "NOT be sent"). A gate that admits what a client asked \
            not to see is a server people turn off; one that withholds what they asked for \
            is a server that says nothing when it matters.
            """)
        }
    }

    @Test func `a client that has asked for nothing is sent nothing at all`() {
        // NOT a floor of `emergency`, which would look like silence and still
        // send an emergency. Nothing means nothing, at every level there is.
        let gate = DiagnosticGate()

        #expect(gate.minimum == nil, """
        the gate holds a level before the client has chosen one. There is no such level: \
        asking for logs is asking for a second writer on the client's stream, and that is \
        the client's decision to make rather than cowork's to make for it.
        """)
        for level in Self.severities {
            #expect(!gate.admits(level), """
            \(level.rawValue) would be sent to a client that never asked to hear anything. \
            Measured: an unsolicited notification landing inside a reply larger than the \
            pipe's buffer splices itself through that reply, and the client is handed a \
            JSON document with another message in the middle of it.
            """)
        }
    }

    @Test func `one call is all it takes, and it is answered from that moment on`() {
        let gate = DiagnosticGate()
        gate.set(.info)

        #expect(gate.minimum == .info)
        #expect(!gate.admits(.debug), """
        debug stays opt-in even then: a client asking to hear what cowork is doing is not \
        asking for everything cowork could possibly say.
        """)
        #expect(gate.admits(.info) && gate.admits(.warning) && gate.admits(.error))
    }

    // MARK: What each event is worth

    @Test func `severity is the event's own and never the emitter's choice`() {
        let id = DispatchID(value: "d_LEVELS")

        #expect(DiagnosticEvent.configurationLoaded(backends: 1, unrunnable: 0, roles: 0)
            .level == .info)
        #expect(DiagnosticEvent.workerSpawned(dispatch: id).level == .info)
        #expect(DiagnosticEvent.workerReaped(dispatch: id, state: .succeeded).level == .info)
        #expect(DiagnosticEvent.boundExpired(dispatch: id, limit: .total).level == .warning, """
        a bound running out is a WARNING: nothing about cowork went wrong and something a \
        caller asked for did not finish.
        """)
        #expect(DiagnosticEvent.settlementFaulted(dispatch: id).level == .error)
    }

    // MARK: A dispatch's life, as cowork says it

    @Test func `a spawn and an ending are said, and nothing a caller wrote is in them`()
        async throws
    {
        // Every string here is somebody else's: a caller's prose, a caller's
        // chosen row, a fake credential of the length cowork would actually
        // redact. None of them may appear in a single field.
        let plantedTask = "PLANTED-TASK-fetch-the-thing"
        let plantedBackend = "PLANTED-BACKEND-row"
        let (registry, recorder) = try registry()
        await registry.diagnose(with: recorder)
        let id = DispatchID(value: "d_SPOKEN")
        try await registry.admit(DispatchRecord(id: id, backend: plantedBackend,
                                                task: plantedTask, workspace: nil))

        guard case let .proceed(token, _) = await registry.authorizeLaunch(id) else {
            Issue.record("the launch should have been authorised"); return
        }
        guard case .continue = await registry.registerSpawn(id, token: token) else {
            Issue.record("the spawn should have registered"); return
        }
        _ = await registry.claim(id, Verdict(state: .succeeded, strength: .declared))
        await registry.settleEvidence(id, output: nil, containment: .unchecked,
                                      sawEOF: .unknown)

        let said = recorder.said
        #expect(said.contains(.workerSpawned(dispatch: id)), """
        a worker holding a task is the first thing worth saying out loud. \(said)
        """)
        #expect(said.contains(.workerReaped(dispatch: id, state: .succeeded)), """
        and its ending is the second, with the state it reached. \(said)
        """)
        for planted in [plantedTask, plantedBackend] {
            #expect(!recorder.rendered.contains(planted), """
            `\(planted)` reached a log line. A log is a sink like any other, and prose \
            somebody else wrote may not enter one: \(recorder.rendered)
            """)
        }
    }

    @Test func `a bound running out names which bound, at warning`() async throws {
        let (registry, recorder) = try registry()
        await registry.diagnose(with: recorder)
        let id = DispatchID(value: "d_BOUND")
        try await registry.admit(DispatchRecord(id: id, backend: "b", task: "t", workspace: nil))
        _ = await registry.claim(id, Verdict(state: .timedOut, diagnostics: ["deadline"],
                                             strength: .exitCodeOnly,
                                             cause: .timedOut(limit: .inputWait, phase: nil)))

        #expect(recorder.said.contains(.boundExpired(dispatch: id, limit: .inputWait)), """
        which bound expired is the whole of what makes the ending honest — `timed_out` has \
        never meant only that a worker computed too long. \(recorder.said)
        """)
    }

    @Test func `an ending that is not a timeout says nothing about bounds`() async throws {
        let (registry, recorder) = try registry()
        await registry.diagnose(with: recorder)
        let id = DispatchID(value: "d_NOT_BOUND")
        try await registry.admit(DispatchRecord(id: id, backend: "b", task: "t", workspace: nil))
        _ = await registry.claim(id, Verdict(state: .cancelled, strength: .exitCodeOnly,
                                             cause: .cancelled(.callerRequested)))

        #expect(!recorder.said.contains(where: { if case .boundExpired = $0 { true } else { false } }),
                "a cancellation is not a bound running out: \(recorder.said)")
    }

    @Test func `evidence that could not be written is said as an error`() async throws {
        let (registry, recorder) = try registry()
        await registry.diagnose(with: recorder)
        let id = DispatchID(value: "d_FAULT")
        try await registry.admit(DispatchRecord(id: id, backend: "b", task: "t", workspace: nil))
        _ = await registry.claim(id, Verdict(state: .failed, strength: .exitCodeOnly))
        // A reason with a plant in it: the reason is the STORE's free text and
        // the one thing a diagnostic must not carry outward.
        await registry.recordSettlementFault(id, because: "PLANTED-REASON-disk went away")

        #expect(recorder.said.contains(.settlementFaulted(dispatch: id)), """
        a transcript that will never arrive is worth saying: a reader watching a session \
        should not have to discover it later from a status. \(recorder.said)
        """)
        #expect(!recorder.rendered.contains("PLANTED-REASON"), """
        and the reason stays in the record, where the one caller entitled to it reads it. \
        \(recorder.rendered)
        """)
    }

    @Test func `a registry nobody attached a sink to says nothing and works`() async throws {
        let (registry, _) = try registry()
        let id = DispatchID(value: "d_SILENT")
        try await registry.admit(DispatchRecord(id: id, backend: "b", task: "t", workspace: nil))
        let claim = await registry.claim(id, Verdict(state: .cancelled, strength: .exitCodeOnly,
                                                     cause: .cancelled(.callerRequested)))

        guard case .won = claim else {
            Issue.record("a registry with no sink must behave exactly as it always did: \(claim)")
            return
        }
    }
}

/// Everything a registry said, and how it renders.
///
/// `rendered` is every field's own text joined, which is what an absence
/// assertion has to search: asserting against the case names alone would pass
/// for an event that carried a secret in a payload nobody looked at.
private final class Recorder: DiagnosticSink, @unchecked Sendable {
    private let lock = NSLock()
    private var events: [DiagnosticEvent] = []

    func say(_ event: DiagnosticEvent) {
        lock.withLock { events.append(event) }
    }

    var said: [DiagnosticEvent] { lock.withLock { events } }

    var rendered: String {
        said.map { event in
            event.name + " " + event.fields.map { key, value in
                switch value {
                case let .word(word): "\(key)=\(word)"
                case let .count(count): "\(key)=\(count)"
                }
            }.sorted().joined(separator: " ")
        }.joined(separator: "\n")
    }
}
