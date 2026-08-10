import CoworkKit
import Testing

/// Dispatch resolution keeps configured providers distinct from absent names,
/// even before a caller supplies the model that makes an endpoint dispatchable.
@Suite
struct ProviderResolutionTests {
    static let ornith = Descriptor(
        executable: "/bin/cat", arguments: [], taskDelivery: .stdinRaw)
    static let configuration = Configuration(
        backends: ["ornith": ornith],
        providers: ["omlx": Provider(baseURL: "http://127.0.0.1:1")])

    let control = RecordingProcessControl()
    let events = RecordingProcessEventSource()
    let records = DispatchRecordsSpy()
    let registry: Registry

    init() {
        registry = Registry(records: records, owner: Epoch.minted())
    }

    private var dispatcher: Dispatcher {
        Dispatcher(configuration: Self.configuration, registry: registry,
                   control: control, events: { [events] in events },
                   workspaces: WorkspacesStub())
    }

    @Test func `a bare provider is refused because a model is required`() async {
        await #expect(throws: Dispatcher.Failure.refused(.modelRequired(named: "omlx"))) {
            try await dispatcher.dispatch(task: "work", backend: "omlx",
                                          workspace: .unconfined)
        }
        #expect(control.calls.isEmpty, "a refusal must not reach the process seam")
        #expect(records.records.isEmpty, "a refusal must not create a dispatch record")
    }

    @Test func `a provider and model still dispatch through the endpoint route`() async throws {
        let id = try await dispatcher.dispatch(task: "work", backend: "omlx/qwen",
                                               workspace: .unconfined)
        let record = try #require(try await registry.record(id))

        #expect(!id.value.isEmpty)
        #expect(record.backend == "omlx/qwen")
        #expect(record.route == .provider(name: "omlx", model: "qwen"))
        #expect(control.calls.isEmpty, "an endpoint dispatch must not reach the process seam")
    }

    @Test func `a name in neither CLI backends nor providers stays unknown`() async throws {
        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await dispatcher.dispatch(task: "work", backend: "missing",
                                          workspace: .unconfined)
        }
        let refusal = try #require(failure)

        guard case let .refused(.noSuchBackend(named, _)) = refusal else {
            Issue.record("an absent name was not refused as noSuchBackend: \(refusal)")
            return
        }
        #expect(named == "missing")
    }

    @Test func `unknown backend alternatives include providers and CLI rows`() async {
        await #expect(throws: Dispatcher.Failure.refused(.noSuchBackend(
            named: "missing", configured: ["omlx", "ornith"]
        ))) {
            try await dispatcher.dispatch(task: "work", backend: "missing",
                                          workspace: .unconfined)
        }
    }
}
