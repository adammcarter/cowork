// Serves `dispatch.profiles.a_project_file_is_read_from_exactly_one_place`, and
// carries no marker: that row's ANCHOR is the journey arm in
// `TheServerAppliesTheProjectsOwnSelectionJourney`, because the rule can be
// broken in a place this file cannot see — a composition root that climbed the
// tree itself and handed this reader whichever directory it found a file in
// would leave every test here green. Both suites run for the row; see
// `use-cases/verifiers/journeys.tsv`.
import CoworkKit
import Foundation
import Testing

/// **A project's selection comes from `<projectRoot>/cowork.toml` and from
/// nowhere else.**
///
/// ```
///   <root>/cowork.toml            READ. the one place.
///   <root>/../cowork.toml         NOT read. no parent search, ever.
///   nothing at <root>             .absent — everything the user authorised
///   a symlink at <root>           REFUSED, and the refusal quotes no content
/// ```
///
/// The location rule is the whole of `docs/adrs/IMPLEMENTATION-GAPS.md:22` —
/// "Permit `./cowork.toml` to select global profiles only; do not search parent
/// directories implicitly" — and it is worth a test of its own because an
/// implicit parent search is the kind of convenience somebody adds later on
/// purpose. Its cost is that a repository checked out inside another one
/// silently inherits a narrowing nobody wrote for it, and the day the outer file
/// is deleted the inner project quietly widens.
///
/// The root is a PARAMETER here rather than the process's working directory,
/// which is the shape the composition root has to preserve: nothing under
/// `Sources/` reads the cwd today (`rg 'currentDirectoryPath|getcwd|PWD'
/// Sources/` finds nothing), and keeping it that way is what lets a future
/// station pass a named canonical root instead of a cwd.
@Suite
struct AProjectFileIsReadFromExactlyOnePlaceTests {

    let control = RecordingProcessControl()
    let events = RecordingProcessEventSource()
    let records = DispatchRecordsSpy()
    let registry: Registry

    init() {
        registry = Registry(records: records, owner: Epoch.minted())
    }

    /// Two rows and a profile naming exactly one of them, so "what this project
    /// may name" has an answer that is neither everything nor nothing.
    private static let global = """
    [cli.alpha]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"

    [cli.secret]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"

    [profile.safe]
    cli = ["alpha"]
    """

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

    // MARK: A1 — one place, and the parent is not it

    @Test func `reads the file in the directory it was given and never one above it`() throws {
        // BOTH HALVES IN ONE TEST, because either alone is satisfied by a
        // reader that is wrong in the other direction: a reader that reads
        // nothing passes "the parent is not read", and a reader that walks
        // upwards passes "this directory is read".
        let outer = try ProjectDirectory()
        try outer.writingProjectFile(#"profiles = ["from-the-parent"]"#)
        let inner = try outer.child("checkout")
        try inner.writingProjectFile(#"profiles = ["from-the-project"]"#)

        let here = try ProjectConfiguration.read(projectRoot: inner.path)
        #expect(here?.selection == .selecting(["from-the-project"]), """
            the project's own cowork.toml was not read. Its selection is \
            \(String(describing: here?.selection)) rather than the one the file at \
            \(inner.projectFilePath) names, so nothing a project writes about itself reaches \
            the server
            """)

        let bare = try outer.child("no-file-of-its-own")
        let above = try ProjectConfiguration.read(projectRoot: bare.path)
        #expect(above == nil, """
            a directory with no cowork.toml of its own picked one up from \
            \(outer.projectFilePath), so a checkout inside another repository silently inherits \
            a narrowing nobody wrote for it — and widens again the day that outer file is \
            deleted: \(String(describing: above))
            """)
    }

    // MARK: A2 — no file at all means everything the user authorised

    /// **A CONTROL, and it is green before the behaviour is built** — the
    /// product reads no project file today, so "no file means everything" is
    /// already true for the wrong reason.
    ///
    /// It earns its place anyway, in the only direction that matters: it is what
    /// stops the fix being "refuse whenever anything is uncertain". A build that
    /// answered a missing file with an empty selection would pass every refusal
    /// test in this slice and leave a user whose project has no file of its own
    /// unable to dispatch to anything at all.
    @Test func `a project with no file of its own keeps every backend the user authorised`()
        async throws
    {
        let project = try ProjectDirectory()
        let file = try Configuration.read(
            source: Self.global,
            project: try ProjectConfiguration.read(projectRoot: project.path))

        #expect(try file.visibleCLIBackends() == nil, """
            a project with no cowork.toml was given a selection anyway, so it can no longer name \
            every backend its user authorised
            """)
        let id = try await dispatcher(file).dispatch(task: "summarise the release notes",
                                                     backend: "secret", workspace: .unconfined)
        #expect(control.spawns.count == 1, """
            a backend no profile narrows away could not be reached from a project that selected \
            nothing at all
            """)
        await endEveryWorker([id])
    }

    // MARK: A7 — a link is not a project file

    @Test func `refuses a symlink where the project file should be`() throws {
        // A project directory is UNTRUSTED. Following a link out of it means
        // cowork parses bytes it was never pointed at — and then says something
        // about them, which is how a refusal becomes a disclosure of a file the
        // caller could not otherwise read.
        let elsewhere = try ProjectDirectory()
        let project = try ProjectDirectory()
        try project.linkingProjectFile(
            at: elsewhere.root.appendingPathComponent("linked.toml"),
            holding: #"profiles = ["\#(Self.linkedContent)"]"#)

        do {
            let read = try ProjectConfiguration.read(projectRoot: project.path)
            Issue.record("""
                a symlink at \(project.projectFilePath) was followed rather than refused, so \
                something outside the project directory decided which bytes cowork parsed. It \
                came back with \(String(describing: read?.selection))
                """)
        } catch {
            #expect(!said(error).contains(Self.linkedContent), """
                the refusal quotes what the link pointed at. A diagnostic about a file cowork \
                declined to trust must not become the way its contents are read out: \
                \(said(error))
                """)
        }
    }

    /// A string that appears nowhere else, so finding it in a diagnostic can
    /// only mean the diagnostic carried the linked file's own bytes.
    private static let linkedContent = "LINKED-FILE-CONTENT-MUST-NOT-BE-QUOTED-BACK"
}
