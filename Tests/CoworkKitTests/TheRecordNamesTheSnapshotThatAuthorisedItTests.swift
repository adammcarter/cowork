// The durable half of
// `dispatch.configuration.a_dispatch_names_the_snapshot_that_authorised_it`.
// The row's `@use-case:` marker lives on the JOURNEY — its verification policy
// asks for a live demo, and a row is bound once — but the store is where "each
// record STORES the digest" can actually be observed, so the required-key rule
// is pinned here.
//
// `@testable` to drive the dispatcher against a fake process seam and to ask
// `Capabilities` for the one derivation of the revision — both internal on
// purpose.
@testable import CoworkKit
import Foundation
import Testing

/// Each record stores the digest of the configuration snapshot that authorised
/// it, decided once at admission and never re-derived.
///
/// ADR 005 clause 8, verbatim: *"Dispatches retain the snapshot evidence needed
/// for later explanation. Each record stores the snapshot digest plus the
/// selected backend, role, profile-selection, protocol, and limit digests.
/// Credential values are never part of a digest or persisted snapshot."*
///
/// **The digest already exists and is already served; it is only missing from
/// the record.** `Capabilities.snapshotRevision(of:)` derives it from a
/// canonical, non-secret rendering of the file — credential REFERENCES, never
/// values — and both `capabilities` and `hands` open with it. So a caller can
/// ask what a server is holding NOW and cannot ask what a finished dispatch was
/// admitted under, which is precisely the question "later explanation" means.
///
/// ```
///   capabilities   configuration-snapshot-revision: cw-snapshot-1-<digest>   ← served
///   hands          configuration-snapshot-revision: cw-snapshot-1-<digest>   ← served
///   a record       nothing                                                   ← this row
/// ```
///
/// **The required-key half is where this row actually lives, and it is why this
/// is a unit test rather than only a journey.** "Each record STORES the digest"
/// is a claim about bytes on disk, and a rendering can be produced by a build
/// that re-derives the value from today's configuration at read time — which
/// would answer the question wrongly in exactly the case the row exists for, a
/// file that has since changed.
///
/// **The version gates the demand and never the contradiction**, on this store's
/// own scar. `Stored.init(from:)` is hand-decoded precisely because a new
/// required field would otherwise make every dispatch already on a user's disk
/// unreadable at upgrade. So a record at the CURRENT version with no revision is
/// damage and is refused; a record at an older version has none because its
/// writer had none, and reads exactly as it always did. This is the same shape
/// `TheRecordKeepsTheRouteAndNeverResplitsTheNameTests` pins for the route, and
/// the same shape `versionThatDemandsACause` is a monument to.
@Suite
struct TheRecordNamesTheSnapshotThatAuthorisedItTests {

    private let root: URL
    private let store: FileSystemDispatchRecords
    private let registry: Registry
    private let control = RecordingProcessControl()
    private let events = RecordingProcessEventSource()

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("snapshot-revision-\(UUID().uuidString)")
        store = try FileSystemDispatchRecords(root: root)
        registry = Registry(records: store, owner: Epoch.minted())
    }

    private func configured(_ toml: String) throws -> Configuration {
        do {
            return try Configuration.read(source: toml)
        } catch {
            Issue.record("""
                the configuration under test did not load, so there was nothing to admit a \
                dispatch against: \(error)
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

    // MARK: The world

    private static let agentRow = """
    [cli.agent]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"
    """

    /// A second file that differs in something the digest is derived FROM, so
    /// "two configurations, two revisions" is a claim about this canonical
    /// rendering rather than about two temporary directories.
    private static let otherRow = """
    [cli.helper]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"
    """

    /// The stored key this slice adds. Named here once, because the RENDERED key
    /// and the STORED key are two surfaces and a slice that spelled them
    /// independently would have two answers to one question.
    ///
    /// camelCase, on this store's own habit — `verdictState`, `sawEOF`,
    /// `standingCarrierPath`. The line a caller reads stays kebab-cased
    /// (`configuration-snapshot-revision`), which has always been a different
    /// surface.
    private static let storedKey = "configurationSnapshotRevision"

    /// Every key a PRE-SLICE writer put in `record.json`, so a fixture can
    /// remove the revision WITHOUT naming it — the damage arms then hold
    /// whatever the field ends up being called, and a later slice that adds a
    /// field and does not revisit this list finds its field stripped and is told
    /// so by the failure.
    private static let preSliceKeys: Set<String> = [
        "version", "id", "backend", "task",
        "workspacePath", "workspaceDevice", "workspaceInode",
        "state", "verdictState", "verdictDiagnostics", "verdictStrength",
        "output", "generation", "containment", "sawEOF", "settlement", "owner",
        "parent", "root",
        "timeoutLimit", "timeoutPhase", "cancellationCause",
        "sessionDriver", "sessionDriverVersion", "sessionDriverFingerprint",
        "sessionCurrentTurn", "sessionLastSuccessfulTurn", "sessionInputTransfer",
        "captureState", "captureDetail",
        "usageSource", "usagePromptTokens", "usageCompletionTokens", "usageTotalTokens",
        "standingProse", "standingBytes",
        "standingCarrierPath", "standingCarrierDevice", "standingCarrierInode",
        "standingOffered", "standingCleanup",
        "continuation",
        "route", "routeRow", "routeModel",
        "provisioned", "everSpawned",
        "teardownArgv", "teardownEndings", "teardownStarted",
        "teardownHookExit", "teardownHookDeadlineExpired", "teardownHookDiagnostics",
        "teardownHookFault", "teardownReclaim",
    ]

    /// The version a PRE-SLICE build stamped: `versionThatCarriesATeardown`, as
    /// it stands before this slice. Written as a literal because the whole point
    /// is to describe bytes THIS build did not write — reading it off the build
    /// under test would let a build that never moved its version define its own
    /// history.
    private static let preSliceVersion = 6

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

    /// One finished dispatch, admitted under this configuration.
    private func admitted(under configuration: Configuration,
                          backend: String = "agent") async throws -> DispatchID {
        let id = try await dispatcher(configuration).dispatch(task: "the work", backend: backend,
                                                              workspace: .unconfined)
        await endEveryWorker([id])
        return id
    }

    // MARK: What is written down

    @Test func `writes down the revision of the snapshot that admitted it`() async throws {
        let file = try configured(Self.agentRow)

        let id = try await admitted(under: file)
        let written = try storedJSON(id)

        #expect(written[Self.storedKey] as? String == Capabilities.snapshotRevision(of: file), """
            the record does not name the snapshot that authorised it. ADR 005 clause 8 says each \
            record stores the snapshot digest, and the digest already exists and is already \
            served on `capabilities` and `hands` — it is only missing from the one place that \
            can answer "what was this dispatch admitted under" after the file has changed. \
            Written: \(written[Self.storedKey] ?? "nothing"), served: \
            \(Capabilities.snapshotRevision(of: file))
            """)
        #expect((written[Self.storedKey] as? String)?.hasPrefix("cw-snapshot-1-") == true, """
            and it is the SAME word `capabilities` serves, not a second derivation. Two answers \
            from one configuration disagreeing about which snapshot it is would be a lie, which \
            is why `Hands` reuses this derivation rather than inventing another: \
            \(written[Self.storedKey] ?? "nothing")
            """)
    }

    @Test func `gives two differently configured servers two different revisions`() async throws {
        // THE ANTI-CONSTANT ARM. A record that merely CARRIES the key is
        // satisfied by a build that writes a fixed string, or by one that writes
        // the same string for every configuration — and either would tell a
        // caller comparing a dispatch against today's snapshot that nothing has
        // changed when everything has.
        let one = try configured(Self.agentRow)
        let other = try configured(Self.otherRow)

        let first = try await admitted(under: one)
        let second = try await admitted(under: other, backend: "helper")
        let firstRevision = try storedJSON(first)[Self.storedKey] as? String
        let secondRevision = try storedJSON(second)[Self.storedKey] as? String

        #expect(firstRevision != nil && secondRevision != nil, """
            one of the two records named no snapshot at all, so nothing below is about identity: \
            \(firstRevision ?? "nothing") and \(secondRevision ?? "nothing")
            """)
        #expect(firstRevision != secondRevision, """
            two records admitted under two different configurations claim the same snapshot, \
            `\(firstRevision ?? "nothing")`. A stored word that does not move with the file is a \
            constant wearing a digest's clothes, and a caller comparing a dispatch against the \
            snapshot it is holding is told they match when they do not.
            """)
        #expect(firstRevision == Capabilities.snapshotRevision(of: one)
            && secondRevision == Capabilities.snapshotRevision(of: other), """
            and each record names ITS OWN configuration's revision rather than the other's — two \
            values that merely differ would also be satisfied by a build that swapped them: \
            \(firstRevision ?? "nothing") / \(secondRevision ?? "nothing")
            """)
    }

    // MARK: The version gates the demand and never the contradiction

    @Test func `refuses a record at this version that names no snapshot`() async throws {
        // Where "each record STORES the digest" actually lives. A partial write,
        // an older binary re-installing a record it did not understand, two
        // binaries sharing a records root — every one produces a record whose
        // version says it carries a revision and does not. Refused, never
        // quietly defaulted: a defaulted revision is a claim about which
        // configuration authorised a dispatch, invented by the reader.
        //
        // The revision is removed by FILTERING to the pre-slice key set rather
        // than by naming it, so this arm holds whatever the field is called.
        let file = try configured(Self.agentRow)
        let id = try await admitted(under: file)

        let written = try storedJSON(id)
        var damaged = written.filter { Self.preSliceKeys.contains($0.key) }
        // The version this build stamped, with the old key set underneath it:
        // the one combination no correct writer has ever produced.
        damaged["version"] = written["version"]
        try rewrite(id, damaged)

        // `cannotRead` BY NAME. "The record is there and cowork cannot make
        // sense of it" and "cowork could not write" are different statements and
        // only the first is what damaged bytes mean; a test that accepted either
        // would pass against a build that failed for a reason of its own.
        do {
            let read = try store.record(id)
            Issue.record("""
                a record whose version says it names a snapshot, and which names none, was read \
                back as though it were ordinary history. Every later answer about what \
                authorised this dispatch is then a guess presented as a record: \
                \(String(describing: read))
                """)
        } catch let fault as DispatchRecordFault {
            guard case .cannotRead = fault else {
                Issue.record("refused as \(fault), which is not what unreadable bytes mean")
                return
            }
        }
    }

    @Test func `reads a record from before this slice as the history it is`() async throws {
        // THE OTHER HALF OF THE GATE, and without it the rule condemns every
        // dispatch already on every user's disk. `Stored.init(from:)` is
        // hand-decoded for exactly this reason: a new required field with no
        // version gate makes an upgrade unreadable, and absence below the
        // version proves only that the writer had nothing to write.
        let file = try configured(Self.agentRow)
        let id = try await admitted(under: file)

        var aged = try storedJSON(id).filter { Self.preSliceKeys.contains($0.key) }
        aged["version"] = Self.preSliceVersion
        try rewrite(id, aged)

        let read = try store.record(id)

        #expect(read?.backend == "agent", """
            a record written by a build that had no snapshot revision to record became \
            unreadable. Every dispatch on every user's disk is one of these, and the demand has \
            to be gated on the version that introduced it: \(String(describing: read))
            """)
        #expect(read?.state.isTerminal == true,
                "and it did not come back with the ending it was settled with")
    }
}
