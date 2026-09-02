//: @use-case:dispatch.configuration.a_row_names_its_credential_once
@testable import CoworkKit
import Foundation
import Testing

/// One key, written once.
///
/// The common row says the same name twice:
///
/// ```
///   credential     = "env:CURSOR_API_KEY"    where cowork READS the secret
///   credential_env = "CURSOR_API_KEY"        which variable the worker gets it in
/// ```
///
/// and the second line is the first line again. The pair exists because those
/// really are two different decisions — a CLI that wants the secret under a name
/// of its own choosing is a real case and keeps working — but the ordinary row
/// is not making the second decision at all, and making it type the answer
/// anyway is how a configuration file grows noise nobody reads.
///
/// So `credential` alone is now a complete statement: the worker is handed a
/// variable named after the credential it points at. `credential_env` still
/// wins wherever it is written, and `credential_env` with nothing to point at
/// is still refused — a destination for a secret nothing names is a row that
/// cannot mean anything.
///
/// The delivery arm is the one that matters. A row that merely PARSES with a
/// destination filled in proves nothing about the worker; the claim is that the
/// secret arrives in the child's environment under that name, so the test reads
/// it off the spawn.
@Suite
struct ARowNamesItsCredentialOnceTests {

    /// Obviously fake, and conspicuous enough to find anywhere it should not be.
    static let sentinel = "s3nt1nel-not-a-real-secret"

    let control = RecordingProcessControl()
    let events = RecordingProcessEventSource()
    let records = DispatchRecordsSpy()
    let registry: Registry

    init() {
        registry = Registry(records: records, owner: Epoch.minted())
    }

    private func row(_ lines: String) -> String {
        """
        [cli.cursor]
        executable = "/bin/cat"
        args = []
        task_delivery = "stdin_raw"
        \(lines)
        """
    }

    private func refusal(loading text: String) -> Configuration.Invalid? {
        do {
            _ = try Configuration.read(source: text)
            return nil
        } catch {
            return error
        }
    }

    /// The spawn the dispatcher asked for, with the credential resolved from an
    /// environment the test owns rather than the machine's.
    private func spawnedEnvironment(
        for configuration: Configuration, holding available: [String: String]
    ) async throws -> [String: String] {
        let dispatcher = Dispatcher(
            configuration: configuration, registry: registry, control: control,
            events: { [events] in events }, workspaces: WorkspacesStub(),
            credentials: EnvironmentCredentials(environment: available))
        let id = try await dispatcher.dispatch(task: "work", backend: "cursor",
                                               workspace: .unconfined)
        let spawn = try #require(control.spawns.first)
        await endEveryWorker([id])
        return spawn.environment
    }

    private func endEveryWorker(_ ids: [DispatchID]) async {
        for identifier in control.spawnedIdentifiers {
            control.markExited(identifier, status: 0)
        }
        events.release()
        for id in ids { _ = await registry.wait(id, for: .seconds(5)) }
    }

    // MARK: 1 · The one-line form

    @Test func `a credential named once fills in its own destination`() throws {
        let configuration = try Configuration.read(
            source: row(#"credential = "env:CURSOR_API_KEY""#))

        let cursor = try #require(configuration.backends["cursor"])
        #expect(cursor.credential == CredentialReference(form: .environment,
                                                         name: "CURSOR_API_KEY"))
        #expect(cursor.credentialEnvironmentKey == "CURSOR_API_KEY")
    }

    /// The arm that proves it, rather than proving the row parsed.
    @Test func `the worker is handed the variable the credential names`() async throws {
        let configuration = try Configuration.read(
            source: row(#"credential = "env:CURSOR_API_KEY""#))

        let environment = try await spawnedEnvironment(
            for: configuration, holding: ["CURSOR_API_KEY": Self.sentinel])

        #expect(environment["CURSOR_API_KEY"] == Self.sentinel,
                "a row that names its credential once still hands the worker the secret")
    }

    // MARK: 2 · An explicit destination is never overridden

    @Test func `a different credential_env still wins`() async throws {
        let configuration = try Configuration.read(source: row("""
        credential = "env:CURSOR_API_KEY"
        credential_env = "AGENT_TOKEN"
        """))

        let cursor = try #require(configuration.backends["cursor"])
        #expect(cursor.credentialEnvironmentKey == "AGENT_TOKEN")

        let environment = try await spawnedEnvironment(
            for: configuration, holding: ["CURSOR_API_KEY": Self.sentinel])
        #expect(environment["AGENT_TOKEN"] == Self.sentinel,
                "the stated destination is the one the worker gets")
        #expect(environment["CURSOR_API_KEY"] == nil,
                "and the default never arrives beside it")
    }

    /// What is written in the owner's live configuration right now. The
    /// duplication becoming optional must not make it wrong.
    @Test func `an identical credential_env still loads`() throws {
        let configuration = try Configuration.read(source: row("""
        credential = "env:CURSOR_API_KEY"
        credential_env = "CURSOR_API_KEY"
        """))

        #expect(configuration.backends["cursor"]?.credentialEnvironmentKey == "CURSOR_API_KEY")
    }

    // MARK: 3 · The half that does not relax

    /// A destination for a secret nothing points at. Refused exactly as before:
    /// only the other half of the both-or-neither rule went away.
    @Test func `a destination with nothing to put in it is still refused`() {
        #expect(refusal(loading: row(#"credential_env = "CURSOR_API_KEY""#))
                == .missingKey(table: "cli.cursor", key: "credential"))
    }

    /// The default goes through the same lock the stated key does. A row
    /// pointing at `env:PATH` would otherwise hand a worker its secret as the
    /// PATH it executes from — the exact write ADR 006 clause 6 protects
    /// against, arriving through a key nobody had to type.
    @Test(arguments: ["PATH", "HOME", "LD_PRELOAD", "COWORK_DISPATCH_ID"])
    func `a defaulted destination that is protected is refused`(_ name: String) {
        #expect(refusal(loading: row(#"credential = "env:\#(name)""#))
                == .protectedEnvironmentKey(table: "cli.cursor", key: name))
    }
}
//: @use-case:end dispatch.configuration.a_row_names_its_credential_once
