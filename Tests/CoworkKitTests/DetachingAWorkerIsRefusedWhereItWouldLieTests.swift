@testable import CoworkKit
import Foundation
import Testing

/// The two dispatches that must not be detached, refused BY NAME and before any
/// side effect.
///
/// Both are silent degradations if they are allowed through, and that is the
/// whole reason they are refusals rather than adjustments:
///
/// ```
///   a row that hands its worker a credential
///        the ring redacts on the way IN — its own words are that nothing
///        unredacted is ever written into its storage — and a detached worker
///        writes straight into a file that has gone past no such door. The
///        resolved value would reach the records store, the sealed generation,
///        and every transcript read out of it.
///   a conversation
///        a turn-taking worker is held together by ONE OPEN PIPE. A detached
///        worker's stdin is a file it read to the end, and no later cowork
///        inherits a descriptor — so `dispatch_reply` would have nowhere to
///        write and `dispatch_finish` nothing to close.
/// ```
///
/// Refused ahead of every side effect, on the rule the interactive refusal
/// already keeps: for a row carrying its task in argv the SPAWN is the
/// disclosure, and no later refusal takes it back.
//: @use-case:dispatch.detach.detaching_is_refused_where_it_would_lie
@Suite
struct DetachingAWorkerIsRefusedWhereItWouldLieTests {
    private let control = RecordingProcessControl()
    private let events = RecordingProcessEventSource()
    private let records = DispatchRecordsSpy()
    private let registry: Registry
    /// A real records root, because a detached run with nowhere to live is
    /// refused for THAT — and a suite testing two other refusals must not be
    /// answered by a third.
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("detach-refusals-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // The secret the row NAMES, present where the row says it is, so the
        // credential gate resolves rather than refusing the pair — the refusal
        // under test is the detachment, and a fixture answered by a missing
        // secret would prove nothing about it.
        setenv(Self.source, "the-resolved-secret", 1)
        registry = Registry(records: records, owner: Epoch.minted(), outputRoot: root)
    }

    private func dispatcher(_ configuration: Configuration) -> Dispatcher {
        Dispatcher(configuration: configuration, registry: registry,
                   control: control, events: { [events] in events },
                   workspaces: WorkspacesStub())
    }

    /// A row whose worker is handed a secret cowork itself resolved.
    private static let source = "COWORK_DETACH_REFUSAL_FIXTURE"

    private var credentialled: Configuration {
        Configuration(
            general: GeneralSettings(workers: .detached),
            backends: ["helper": Descriptor(
                executable: "/bin/cat", arguments: [], taskDelivery: .stdinRaw,
                // What `admittingCLICredential` would have put there: the
                // destination key, and cowork's resolved value under it.
                // The destination key and cowork's resolved value under it —
                // exactly the state `admittingCLICredential` leaves behind, and
                // exactly what `resolvedCredential` reads. No `credential`
                // REFERENCE, so the credential gate has nothing to resolve
                // afresh and the fixture is not answered by a missing-secret
                // fault instead of the refusal under test.
                credential: CredentialReference(form: .environment, name: Self.source),
                credentialEnvironmentKey: "HELPER_KEY")])
    }

    /// A row that holds a conversation.
    private var conversational: Configuration {
        Configuration(
            backends: ["helper": Descriptor(
                executable: "/bin/cat", arguments: [], taskDelivery: .stdinRaw,
                session: SessionSelection(driver: SessionDriver.coworkSessionV1.identifier,
                                          bounds: .unbounded))])
    }

    private func detaching(_ configuration: Configuration,
                           interactive: Bool = false) async -> Dispatcher.Failure? {
        do {
            _ = try await dispatcher(configuration).dispatch(
                task: "work", backend: "helper", workspace: .unconfined,
                interactive: interactive, intent: "a refusal test",
                workers: .detached)
            return nil
        } catch let failure as Dispatcher.Failure {
            return failure
        } catch {
            Issue.record("an unexpected error kind: \(error)")
            return nil
        }
    }

    // MARK: A credential the transcript would carry

    /// It is ADMITTED now. Until 2026-09-03 this was a refusal, on the ground
    /// that a detached worker writes to a file nothing redacts on the way in.
    /// The sealed generation is now produced by running that file through the
    /// ring's own redactor, so the ground is gone — and with it a rule that
    /// made every credentialled row unable to detach, which on the owner's
    /// machine was every row that mattered.
    @Test func `a detached dispatch to a credentialled row is admitted`() async {
        if case let .refused(refusal) = await detaching(credentialled) {
            Issue.record("a credentialled row was refused detachment: \(refusal)")
        }
        #expect(await control.detachedSpawns.count == 1,
                "the credentialled row was admitted and then not spawned detached")
    }

    @Test func `nothing is spawned for a refused detachment`() async {
        _ = await detaching(conversational)
        // AHEAD OF EVERY SIDE EFFECT. For a row carrying its task in argv the
        // spawn IS the disclosure, so a refusal that arrived after one would
        // have run the user's agent on work it then declined to record.
        #expect(await control.spawns.isEmpty)
    }

    @Test func `the same row runs perfectly well attached`() async {
        // Without this the refusal above could be produced by a build that
        // refused every credentialled row, and the test would pass on a defect.
        var configuration = credentialled
        configuration = Configuration(general: GeneralSettings(workers: .attached),
                                      backends: configuration.backends)
        do {
            _ = try await dispatcher(configuration).dispatch(
                task: "work", backend: "helper", workspace: .unconfined,
                intent: "the attached control")
        } catch {
            Issue.record("a credentialled row was refused while attached: \(error)")
        }
    }

    // MARK: A conversation with no channel to hold it

    @Test func `a detached conversation is refused by name`() async {
        guard case let .refused(.detachedConversation(named)) =
            await detaching(conversational, interactive: true) else {
            Issue.record("a conversation was detached, or refused for something else")
            return
        }
        #expect(named == "helper")
    }

    @Test func `a one shot dispatch to a conversational row detaches fine`() async {
        // The row CAN hold a conversation; this dispatch does not ask it to.
        // Refusing here as well would refuse detachment for every row that
        // happens to declare a session driver, which is a different rule from
        // the one being kept.
        let refusal = await detaching(conversational)
        #expect(refusal == nil, "a one-shot dispatch was refused for the row's session block")
    }

    // MARK: The layering, at the dispatcher

    @Test func `a machine that detaches nothing spawns an attached worker`() async {
        let plain = Configuration(backends: [
            "helper": Descriptor(executable: "/bin/cat", arguments: [], taskDelivery: .stdinRaw),
        ])
        _ = try? await dispatcher(plain).dispatch(
            task: "work", backend: "helper", workspace: .unconfined, intent: "the standing answer")
        #expect(await control.detachedSpawns.isEmpty)
        #expect(!(await control.spawns.isEmpty))
    }
}
//: @use-case:end dispatch.detach.detaching_is_refused_where_it_would_lie
