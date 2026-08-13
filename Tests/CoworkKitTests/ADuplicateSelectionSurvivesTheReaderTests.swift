//: @use-case:dispatch.profiles.selecting_several_is_union_and_never_an_order
import CoworkKit
import Foundation
import Testing

/// **The refusal of `profiles = ["local", "local"]` is only real if the reader
/// hands the resolver the list the project actually wrote.**
///
/// `ProfileResolution` refuses a repeated name correctly, and `ProfileTests`
/// proves it — by typing `.selecting(["local", "local"])` out itself. Between a
/// project's `./cowork.toml` and that refusal sits `Configuration.selection(in:)`,
/// and a single `Set` in there disarms the whole rule without touching the
/// resolver at all: the duplicate is gone before anybody can object to it.
///
/// ```
///   profiles = ["local", "local"]
///        │
///        ├─ carried whole   -> duplicateProfileSelected, the project is told
///        └─ collapsed       -> ["local"], loads silently, and naming a profile
///                             twice becomes legal configuration
/// ```
///
/// `ConfigurationTests` does call that reader, with `[]`, `["local"]` and a few
/// values that are not lists — and a one-element list survives any deduplication
/// there has ever been. So the case is written here, from project text, and
/// judged by what the product then does.
@Suite
struct ADuplicateSelectionSurvivesTheReaderTests {

    let control = RecordingProcessControl()
    let events = RecordingProcessEventSource()
    let records = DispatchRecordsSpy()
    let registry: Registry

    init() {
        registry = Registry(records: records, owner: Epoch.minted())
    }

    /// Two profiles, sharing nothing, so a union is visible as a union.
    private static let twoProfiles = """
    [cli.opencode]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"

    [cli.helper]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"

    [profile.local]
    cli = ["opencode"]

    [profile.hosted]
    cli = ["helper"]
    """

    /// The user's global file and the project's own file, each read by the
    /// reader that actually reads it. Only the join is spelled out here — see
    /// `AProfileKeyMeansWhatTheFileSaysTests` for why the product has none yet.
    private func loaded(global: String, project: String) throws -> Configuration {
        let file: Configuration
        do {
            file = try Configuration.read(source: global)
        } catch {
            Issue.record("the global configuration under test did not load at all: \(error)")
            throw error
        }
        let selection = try Configuration.selection(in: try CoworkTOML.read(project))
        return Configuration(backends: file.backends,
                             unrunnableBackends: file.unrunnableBackends,
                             configuredExecutables: file.configuredExecutables,
                             providers: file.providers,
                             declaredProviderPaths: file.declaredProviderPaths,
                             profiles: file.profiles,
                             selection: selection,
                             unimplemented: file.unimplemented,
                             retention: file.retention)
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

    // MARK: The duplicate reaches the rule that refuses it

    @Test func `a project naming one profile twice is refused rather than quietly deduplicated`()
        async throws
    {
        // Naming something twice is the one spelling that could be read as
        // ranking or weight, and a profile is an allow-list. Absorbing the
        // repeat makes the file legal and the reading plausible — which is
        // exactly why the repeat is refused instead of counted.
        let file = try loaded(global: Self.twoProfiles,
                              project: #"profiles = ["local", "local"]"#)

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(file).dispatch(task: "summarise the release notes",
                                                     backend: "opencode", workspace: .unconfined)
        }
        let refusal = try #require(failure, """
            a project file naming `local` twice loaded and ran. The duplicate never reached the \
            rule that refuses it, so writing a profile twice is now legal configuration that \
            means nothing
            """)

        #expect(refusal.message.contains("duplicateProfileSelected"), """
            the refusal does not name the repeat, so a caller cannot tell it from any other \
            unusable file: \(refusal.message)
            """)
        #expect(control.calls.isEmpty, "and something started anyway: \(control.calls)")
        await endEveryWorker([])
    }

    @Test func `the reader carries a repeated name through to the resolver`() throws {
        // The same claim asked of the reader alone, so a failure says WHERE the
        // duplicate was lost rather than only that the dispatch went through.
        #expect(try Configuration.selection(in: CoworkTOML.read(#"profiles = ["local", "local"]"#))
            == .selecting(["local", "local"]), """
            the project's own file said `local` twice and the selection handed on says it once. \
            The resolver's refusal is then unreachable from any real project file
            """)
    }

    // MARK: And two different names are a union, not an error

    @Test func `a project naming two profiles reaches both of them`() async throws {
        // THE CONTROL, and the row's own headline. Without it the arm above is
        // satisfied by a reader that refuses every selection with more than one
        // entry — which would refuse the union this feature exists to provide.
        let file = try loaded(global: Self.twoProfiles,
                              project: #"profiles = ["local", "hosted"]"#)

        var ids: [DispatchID] = []
        for backend in ["opencode", "helper"] {
            ids.append(try await dispatcher(file).dispatch(task: "summarise the release notes",
                                                           backend: backend,
                                                           workspace: .unconfined))
        }

        #expect(control.spawns.count == 2, """
            selecting two profiles did not make both their members reachable: \(control.calls)
            """)
        await endEveryWorker(ids)
    }

    @Test func `a project naming one profile reaches that one and not the other`() async throws {
        // The other half of the control: the union above must not be a reader
        // that ignores the selection and grants everything.
        let file = try loaded(global: Self.twoProfiles, project: #"profiles = ["local"]"#)

        let id = try await dispatcher(file).dispatch(task: "summarise the release notes",
                                                     backend: "opencode", workspace: .unconfined)
        #expect(control.spawns.count == 1, "the selected profile's own member was unreachable")

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(file).dispatch(task: "summarise the release notes",
                                                     backend: "helper", workspace: .unconfined)
        }
        let refusal = try #require(failure, "a profile nobody selected handed over its member")
        #expect(refusal.message.contains("not available to this project"), """
            selecting narrows, and the refusal has to say so: \(refusal.message)
            """)

        await endEveryWorker([id])
    }
}
//: @use-case:end dispatch.profiles.selecting_several_is_union_and_never_an_order
