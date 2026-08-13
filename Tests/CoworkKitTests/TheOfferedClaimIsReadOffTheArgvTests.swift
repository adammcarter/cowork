import CoworkKit
import Foundation
import Testing

/// `standing.offered=argv` is DERIVED from the argument array cowork is about to
/// launch, and never from the presence of a configuration key.
///
/// ```
///   standing_args names the carrier   →  the path is in argv  →  carriage = argv
///   standing_args names something else →  the path is NOWHERE →  carriage = nil
/// ```
///
/// **Why this is a unit suite and not a journey.** Round 4's defect is defended
/// twice over, and the outer door is shut so tightly that the inner one cannot
/// be reached from outside the process:
///
///   1. `Configuration.read` refuses a row whose `standing_args` never contains
///      `{standing_file}` — the load fails and the server exits before it serves
///      a tool. That door is pinned by
///      `dispatch.standing.a_standing_flag_list_that_never_names_the_file_is_refused_at_load`.
///   2. `Dispatcher.launch` derives `offered` from `invocation.arguments`.
///
/// Because (1) holds, no configuration the shipped binary accepts can ever make
/// (2) disagree with the config key it replaced: prose is refused at dispatch
/// unless the row carries standing, a carrying row's `standing_args` is
/// guaranteed to hold the token, and the token is guaranteed to be substituted
/// into argv. So a journey CANNOT tell the two derivations apart — measured: the
/// whole 863-test journey suite passes with `offered` reverted to
/// `!backend.standingArguments.isEmpty`.
///
/// The rule is still load-bearing, because it is the only thing standing between
/// a caller and a false `standing.offered=argv` if the loader's guard is ever
/// relaxed, or if a second source of `Descriptor` values is ever added beside
/// the TOML reader. `Configuration.init` is the seam that lets this suite build
/// the row the reader forbids and ask the Dispatcher the question directly.
///
/// The two tests are a PAIR on purpose. The first alone is satisfied by a build
/// that never records carriage at all; the second is what makes `nil` mean "the
/// argv did not bear it out" rather than "this build says nothing".
///
/// **It carries no `@use-case` marker deliberately.** The span for
/// `dispatch.standing.the_record_says_what_cowork_did_and_never_what_the_worker_read`
/// belongs to `AStandingRecordStopsAtWhatCoworkObservedJourney`, and a second
/// one here is a `DUPLICATE_BINDING_SLUG` integrity error. This suite reaches
/// the row through the verifier regex in `use-cases/verifiers/journeys.tsv`,
/// which is what runs it beside the journey.
@Suite
struct TheOfferedClaimIsReadOffTheArgvTests {

    private let root: URL
    private let store: FileSystemDispatchRecords
    private let registry: Registry
    private let control = RecordingProcessControl()
    private let events = RecordingProcessEventSource()

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("offered-argv-\(UUID().uuidString)")
        store = try FileSystemDispatchRecords(root: root)
        // A REAL records root: this dispatch carries standing prose, and the
        // carrier is a file cowork writes under its own root. A registry with
        // nowhere to put one refuses before any argv exists.
        registry = Registry(records: store, owner: Epoch.minted(), outputRoot: root)
    }

    /// A standing-carrying row, built through `Configuration.init` rather than
    /// read from TOML.
    ///
    /// Deliberate: `Configuration.read` refuses the token-less spelling at load,
    /// which is exactly why this question cannot be asked through a config file.
    /// Both keys are present either way, so `carriesStanding` is true and the
    /// dispatch-time `standing-not-wired` refusal does not fire.
    private func configured(standingArguments: [String]) -> Configuration {
        Configuration(backends: ["harness": Descriptor(
            executable: "/bin/sh",
            arguments: ["run", "{task}"],
            taskDelivery: .argv,
            standingFile: "{workspace}/.cowork-standing.md",
            standingArguments: standingArguments)])
    }

    private func dispatcher(_ configuration: Configuration) -> Dispatcher {
        Dispatcher(configuration: configuration, registry: registry, control: control,
                   events: { [events] in events }, workspaces: WorkspacesStub())
    }

    /// What cowork launched, and what it wrote down about the carrier — read
    /// from two independent places so neither can confirm the other.
    private func dispatched(
        _ standingArguments: [String]
    ) async throws -> (argv: [String], carrier: String, carriage: StandingEvidence.Carriage?,
                       id: DispatchID) {
        let id = try await dispatcher(configured(standingArguments: standingArguments)).dispatch(
            task: "summarise the release notes", backend: "harness",
            workspace: .granted(path: "/anywhere"), standing: "answer in British English")
        let spawn = try #require(control.spawns.first, """
            nothing was launched, so there is no argv for the claim to be about
            """)
        let recorded = try #require(try store.record(id), "the dispatch left no record at all")
        let standing = try #require(recorded.standing, """
            the record carries no standing evidence, so it says nothing about a carrier the \
            caller supplied prose for
            """)
        let carrier = try #require(standing.claim?.path, """
            cowork claimed no carrier, so there is no path for the argv to have named or missed
            """)
        return (spawn.invocation.arguments, carrier, standing.carriage, id)
    }

    private func endEveryWorker(_ ids: [DispatchID]) async {
        for identifier in control.spawnedIdentifiers {
            control.markExited(identifier, status: 0)
        }
        events.release()
        for id in ids { _ = await registry.wait(id, for: .seconds(5)) }
    }

    @Test func `claims no argv carriage when the launched arguments never named the carrier`()
        async throws
    {
        // A flag list that is present, non-empty, and points at a path of its
        // own. Every configuration-shaped question — "is `standing_args` set?",
        // "does the row carry standing?" — answers YES here, and the worker is
        // still never told where its rules are.
        let launched = try await dispatched(["--rules-file", "/a/fixed/path.md"])

        // The premise, PROVEN from the argv rather than assumed. Without this
        // the test could pass on a build that happened to put the carrier in
        // and record `nil` anyway, which is a different bug wearing this
        // assertion's clothes.
        #expect(!launched.argv.contains { $0.contains(launched.carrier) }, """
            the fixture proves nothing unless the worker really was launched without the carrier \
            in its arguments. It was launched with: \(launched.argv), and the carrier cowork \
            claimed is `\(launched.carrier)`
            """)
        #expect(launched.carriage == nil, """
            the record claims the carrier was `\(launched.carriage?.rawValue ?? "nil")`-carried \
            for a path that never entered the argv. A caller reading this believes rules are in \
            force that no worker was ever pointed at — round 4's defect exactly. The argv was: \
            \(launched.argv)
            """)

        await endEveryWorker([launched.id])
    }

    @Test func `claims argv carriage when the launched arguments did name the carrier`()
        async throws
    {
        // The mirror, and the reason the assertion above means something: a
        // build that simply never recorded carriage would satisfy it, and would
        // fail here.
        let launched = try await dispatched(["--rules-file", "{standing_file}"])

        #expect(launched.argv.contains { $0.contains(launched.carrier) }, """
            the carrier `\(launched.carrier)` is nowhere in the argv, so this row never rendered \
            its standing arguments at all and the mirror proves nothing: \(launched.argv)
            """)
        #expect(launched.carriage == .argv, """
            the carrier's path IS in the argv cowork launched and the record does not say so, so \
            a build recording nothing at all would pass the assertion next door: \
            \(launched.carriage?.rawValue ?? "nil")
            """)

        await endEveryWorker([launched.id])
    }
}
