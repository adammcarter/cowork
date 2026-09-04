@testable import CoworkKit
import Foundation
import Testing

/// One harness, several providers, one key each.
///
/// A CLI row carries ONE credential today, which is exactly right for a row
/// that speaks to one place. It is wrong for a harness like `opencode`, which
/// fronts several providers and needs a different key for each — and a list of
/// credentials on the row would not help, because nothing in the list would say
/// WHICH key belongs to the model being dispatched.
///
/// So a row names the providers the owner has already declared:
///
/// ```
///   [cli.opencode]
///   model_args = ["-m", "{model}"]
///   providers  = ["nvidia", "omlx"]
/// ```
///
/// and a dispatch of `opencode/nvidia/nemotron` hands the worker NVIDIA's
/// credential and nothing else. The provider is the first segment OF THE MODEL:
/// everything after the row's own name is the model, exactly as today.
@Suite
struct ARowFrontsSeveralProvidersTests {

    static let nvidiaSecret = "s3nt1nel-nvidia-not-a-real-secret"
    static let omlxSecret = "s3nt1nel-omlx-not-a-real-secret"

    let control = RecordingProcessControl()
    let events = RecordingProcessEventSource()
    let records = DispatchRecordsSpy()
    let registry: Registry
    /// A durable root, because one arm here detaches — and a detached worker
    /// with nowhere to write its bytes is refused before the record is born.
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fronted-providers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        registry = Registry(records: records, owner: Epoch.minted(), outputRoot: root)
    }

    /// Two providers with keys and one without, and a row that fronts the two
    /// credentialled ones.
    private func file(row: String, providers: String = """
    [provider.nvidia]
    kind       = "openai_compatible"
    base_url   = "https://integrate.api.nvidia.com"
    credential = "env:NVIDIA_API_KEY"

    [provider.omlx]
    kind       = "openai_compatible"
    base_url   = "http://192.168.64.1:8062"
    credential = "env:OMLX_API_KEY"
    """) -> String {
        """
        \(providers)

        [cli.opencode]
        executable = "/bin/cat"
        args = []
        task_delivery = "stdin_raw"
        \(row)
        """
    }

    private func ordinaryFile(_ extra: String = "") -> String {
        file(row: """
        model_args = ["-m", "{model}"]
        providers  = ["nvidia", "omlx"]
        \(extra)
        """)
    }

    private func refusal(loading text: String) -> Configuration.Invalid? {
        do {
            _ = try Configuration.read(source: text)
            return nil
        } catch {
            return error
        }
    }

    private func dispatcher(_ configuration: Configuration,
                            holding available: [String: String]) -> Dispatcher {
        Dispatcher(configuration: configuration, registry: registry, control: control,
                   events: { [events] in events }, workspaces: WorkspacesStub(),
                   credentials: EnvironmentCredentials(environment: available))
    }

    @discardableResult
    private func spawn(_ name: String, in configuration: Configuration,
                       holding available: [String: String])
        async throws -> RecordingProcessControl.Spawn {
        let dispatcher = dispatcher(configuration, holding: available)
        let id = try await dispatcher.dispatch(task: "work", backend: name,
                                               workspace: .unconfined)
        let spawn = try #require(control.spawns.first)
        await endEveryWorker([id])
        return spawn
    }

    private func endEveryWorker(_ ids: [DispatchID]) async {
        for identifier in control.spawnedIdentifiers {
            control.markExited(identifier, status: 0)
        }
        events.release()
        for id in ids { _ = await registry.wait(id, for: .seconds(5)) }
    }

    // MARK: 1 · The row is read

    @Test func `a row says which providers it fronts`() throws {
        let configuration = try Configuration.read(source: ordinaryFile())
        let row = try #require(configuration.backends["opencode"])

        #expect(row.frontedProviders == ["nvidia", "omlx"])
        #expect(row.frontsProviders)
        #expect(row.credential == nil,
                "the row itself names no credential — each provider names its own")
    }

    /// Rule 5. Two complete answers to "which key does this worker get", and
    /// nothing in the file says which wins.
    @Test func `a row may not both front providers and name its own credential`() {
        #expect(refusal(loading: ordinaryFile(#"credential = "env:ANY_KEY""#))
            == .rowFrontsProvidersAndNamesACredential(table: "cli.opencode"))
        #expect(refusal(loading: ordinaryFile(#"credential_env = "ANY_KEY""#))
            == .rowFrontsProvidersAndNamesACredential(table: "cli.opencode"))
    }

    /// Rule 3. Refused where it was written, like every other closed-schema
    /// fault — not discovered on a dispatch that finds nothing behind the name.
    @Test func `a fronted provider with no row of its own is refused at load`() {
        let text = file(row: """
        model_args = ["-m", "{model}"]
        providers  = ["nvidia", "typo"]
        """)
        #expect(refusal(loading: text)
            == .rowFrontsUnknownProvider(table: "cli.opencode", provider: "typo"))
    }

    @Test func `a row that fronts nothing is refused`() {
        let text = file(row: """
        model_args = ["-m", "{model}"]
        providers  = []
        """)
        #expect(refusal(loading: text) == .rowFrontsNoProvider(table: "cli.opencode"))
    }

    /// A `providers` row is dispatched as `row/<provider>/<model>` and in no
    /// other way, so a row with nowhere to put a model is a row no dispatch can
    /// ever reach. Refused where it was written.
    @Test func `fronting providers without model_args is refused`() {
        let text = file(row: #"providers = ["nvidia"]"#)
        #expect(refusal(loading: text) == .missingKey(table: "cli.opencode", key: "model_args"))
    }

    /// Rule 3's other half, decided: a KEYLESS provider is a valid member that
    /// delivers nothing. oMLX on the LAN needs no key, and a rule that refused
    /// it would make the row that motivated this feature unwritable.
    @Test func `a keyless provider is a member that delivers no key`() async throws {
        let configuration = try Configuration.read(source: file(row: """
        model_args = ["-m", "{model}"]
        providers  = ["nvidia", "omlx"]
        """, providers: """
        [provider.nvidia]
        kind       = "openai_compatible"
        base_url   = "https://integrate.api.nvidia.com"
        credential = "env:NVIDIA_API_KEY"

        [provider.omlx]
        kind     = "openai_compatible"
        base_url = "http://192.168.64.1:8062"
        """))

        let spawn = try await spawn("opencode/omlx/qwen", in: configuration,
                                    holding: ["NVIDIA_API_KEY": Self.nvidiaSecret])
        #expect(spawn.environment["NVIDIA_API_KEY"] == nil,
                "a keyless provider delivers nothing, and never somebody else's key")
        #expect(spawn.environment["OMLX_API_KEY"] == nil)
    }

    // MARK: 2 · Least privilege

    @Test func `the worker is handed exactly the named provider's key`() async throws {
        let configuration = try Configuration.read(source: ordinaryFile())

        let spawn = try await spawn("opencode/nvidia/nemotron-3-super", in: configuration,
                                    holding: ["NVIDIA_API_KEY": Self.nvidiaSecret,
                                              "OMLX_API_KEY": Self.omlxSecret])

        #expect(spawn.environment["NVIDIA_API_KEY"] == Self.nvidiaSecret,
                "the provider's credential arrives under the reference's own name")
        #expect(spawn.environment["OMLX_API_KEY"] == nil,
                "and the other provider's key is not in this worker's environment")
    }

    @Test func `the other provider gets its own key and only that`() async throws {
        let configuration = try Configuration.read(source: ordinaryFile())

        let spawn = try await spawn("opencode/omlx/qwen3", in: configuration,
                                    holding: ["NVIDIA_API_KEY": Self.nvidiaSecret,
                                              "OMLX_API_KEY": Self.omlxSecret])

        #expect(spawn.environment["OMLX_API_KEY"] == Self.omlxSecret)
        #expect(spawn.environment["NVIDIA_API_KEY"] == nil)
    }

    /// The model keeps its provider segment: everything after the row's name is
    /// the model, and `-m nvidia/nemotron-3-super` is what opencode is told.
    @Test func `the model reaches argv whole`() async throws {
        let configuration = try Configuration.read(source: ordinaryFile())

        let spawn = try await spawn("opencode/nvidia/nemotron-3-super", in: configuration,
                                    holding: ["NVIDIA_API_KEY": Self.nvidiaSecret])

        #expect(spawn.invocation.arguments == ["-m", "nvidia/nemotron-3-super"])
    }

    // MARK: 3 · Refusals

    /// Rule 2, by name and before anything spawns.
    @Test func `a provider the row does not front is refused by name`() async throws {
        let configuration = try Configuration.read(source: ordinaryFile())
        let dispatcher = dispatcher(configuration,
                                    holding: ["NVIDIA_API_KEY": Self.nvidiaSecret])

        await #expect(throws: Dispatcher.Failure.refused(
            .providerNotFronted(named: "opencode/openai/gpt", row: "opencode",
                                provider: "openai", fronted: ["nvidia", "omlx"]))) {
            try await dispatcher.dispatch(task: "work", backend: "opencode/openai/gpt",
                                          workspace: .unconfined)
        }
        #expect(control.spawns.isEmpty, "nothing is started for a provider nobody fronted")
    }

    /// Rule 6, decided: refused. A multi-provider harness at its own default is
    /// a choice the caller did not make, and cowork does not make it for them.
    @Test func `a bare dispatch to a providers row is refused by name`() async throws {
        let configuration = try Configuration.read(source: ordinaryFile())
        let dispatcher = dispatcher(configuration,
                                    holding: ["NVIDIA_API_KEY": Self.nvidiaSecret])

        await #expect(throws: Dispatcher.Failure.refused(
            .providerRequired(named: "opencode", fronted: ["nvidia", "omlx"]))) {
            try await dispatcher.dispatch(task: "work", backend: "opencode",
                                          workspace: .unconfined)
        }
        #expect(control.spawns.isEmpty)
    }

    /// Rule 4. The absent key refuses ONLY the dispatch that needs it.
    @Test func `a missing key refuses only the dispatch that needs it`() async throws {
        let configuration = try Configuration.read(source: ordinaryFile())

        let spawn = try await spawn("opencode/nvidia/nemotron", in: configuration,
                                    holding: ["NVIDIA_API_KEY": Self.nvidiaSecret])
        #expect(spawn.environment["NVIDIA_API_KEY"] == Self.nvidiaSecret,
                "nvidia runs perfectly well with the omlx key absent")

        let dispatcher = dispatcher(configuration,
                                    holding: ["NVIDIA_API_KEY": Self.nvidiaSecret])
        await #expect(throws: Dispatcher.Failure.refused(.credentialUnresolvable(
            named: "opencode/omlx/qwen3",
            reference: CredentialReference(form: .environment, name: "OMLX_API_KEY")))) {
            try await dispatcher.dispatch(task: "work", backend: "opencode/omlx/qwen3",
                                          workspace: .unconfined)
        }
    }

    // MARK: 4 · The value cowork resolved is redacted, and frozen by name

    @Test func `the provider's secret is what gets redacted`() async throws {
        let configuration = try Configuration.read(source: ordinaryFile())
        let dispatcher = dispatcher(configuration,
                                    holding: ["NVIDIA_API_KEY": Self.nvidiaSecret,
                                              "OMLX_API_KEY": Self.omlxSecret])
        let id = try await dispatcher.dispatch(task: "work",
                                               backend: "opencode/nvidia/nemotron",
                                               workspace: .unconfined)
        events.offer(Data("the key is \(Self.nvidiaSecret)\n".utf8),
                     on: events.armedDescriptors[0])
        await endEveryWorker([id])

        let transcript = try #require(try records.record(id)?.output?.standardOutput.text)
        #expect(!transcript.contains(Self.nvidiaSecret),
                "the value cowork resolved is not echoed back: \(transcript)")
        #expect(transcript.contains("the key is"),
                "anti-vacuity: the worker's own bytes are still there")
    }

    /// A detached run's adopter resolves the FROZEN reference to redact, so the
    /// reference stored must be the one this dispatch actually used.
    @Test func `a detached run freezes the provider's own reference`() async throws {
        let configuration = try Configuration.read(source: ordinaryFile("""

        [cli.opencode.workers]
        attachment = "detached"
        """))
        let dispatcher = dispatcher(configuration,
                                    holding: ["NVIDIA_API_KEY": Self.nvidiaSecret,
                                              "OMLX_API_KEY": Self.omlxSecret])
        let id = try await dispatcher.dispatch(task: "work",
                                               backend: "opencode/nvidia/nemotron",
                                               workspace: .unconfined)

        let record = try #require(try records.record(id))
        #expect(record.credentialReference == "env:NVIDIA_API_KEY",
                "the reference frozen is the one this dispatch used, not the row's")
    }

    // MARK: 5 · Two files that front different providers are two contracts

    /// A row's fronted list decides which SECRET every dispatch to it is handed,
    /// which is exactly why `credential` and `credential_env` are already in the
    /// snapshot revision. A file that moved `omlx` out of the list and `openai`
    /// in is a different contract, and a revision that could not tell them apart
    /// would be quoted in every `status` reply as the configuration that
    /// authorised the work.
    @Test func `changing which providers a row fronts changes the snapshot`() throws {
        let both = try Configuration.read(source: ordinaryFile())
        let one = try Configuration.read(source: file(row: """
        model_args = ["-m", "{model}"]
        providers  = ["nvidia"]
        """))

        #expect(Capabilities.snapshotRevision(of: both)
            != Capabilities.snapshotRevision(of: one),
            "two files handing a worker different credentials claimed to be one snapshot")
    }

    /// The same fact at the other boundary. A follow-up compares the row that
    /// issued the handle against the row configured now, and refuses a MOVE the
    /// caller has not acknowledged — so a row that has since stopped fronting
    /// the provider whose key its predecessor used must not fingerprint the same.
    @Test func `changing which providers a row fronts changes its fingerprint`() throws {
        let both = try #require(try Configuration.read(source: ordinaryFile())
            .backends["opencode"])
        let one = try #require(try Configuration.read(source: file(row: """
        model_args = ["-m", "{model}"]
        providers  = ["nvidia"]
        """)).backends["opencode"])

        let commitment = ContinuationCommitment.minted(under: nil)
        #expect(ContinuationFingerprint.measuring("opencode", both, committing: commitment).value
            != ContinuationFingerprint.measuring("opencode", one, committing: commitment).value,
            "a row that stopped fronting a provider kept its predecessor's fingerprint")
    }

    // MARK: 6 · What the two read-only tools say

    /// Rule 7. A caller choosing a backend has to see which providers a row
    /// fronts BEFORE it names one, exactly as it has to see that the row takes
    /// a model — because naming one it does not front is refused.
    @Test func `backend_list reports which providers a row fronts`() async throws {
        let configuration = try Configuration.read(source: ordinaryFile())
        let listing = try await Capabilities(configuration: configuration)
            .rendered(credentials: EnvironmentCredentials(environment: [:]))

        #expect(listing.contains("providers: nvidia, omlx"))
    }

    /// A row that fronts none says so, rather than carrying an empty field
    /// somebody would read as "no providers reachable".
    @Test func `a row that fronts none says nothing about providers`() async throws {
        let configuration = try Configuration.read(source: file(row: "", providers: ""))
        let listing = try await Capabilities(configuration: configuration)
            .rendered(credentials: EnvironmentCredentials(environment: [:]))

        #expect(!listing.contains("providers:"))
    }

    /// Rule 7's other half, decided: PROVING a `providers` row needs a model,
    /// because proving is a dispatch and a bare dispatch is refused. Said as
    /// `not_attempted` rather than `not_proven`: cowork did not look, and a row
    /// reported unable to write a file it was never asked to write is a false
    /// statement about the harness.
    @Test func `proving a providers row needs a model`() async throws {
        let configuration = try Configuration.read(source: ordinaryFile())
        let hands = Hands(configuration: configuration,
                          dispatcher: dispatcher(configuration, holding: [:]),
                          registry: registry)

        let answer = try await hands.rendered(for: "opencode")
        #expect(answer.contains("hands: not_attempted"))
        #expect(answer.contains("basis: provider_required"))
        #expect(control.spawns.isEmpty, "and nothing was run to find that out")
    }
}
