//: @use-case:dispatch.configuration.a_secret_written_into_a_rows_environment_is_refused_by_name
@testable import CoworkKit
import Foundation
import Testing

/// The claim that the vocabulary is SHARED, asserted rather than described.
///
/// Two readers refuse a secret on its name — a provider's URL query parameter
/// and a CLI row's environment variable — and the failure this suite exists to
/// prevent is the ordinary one: somebody adds a name to close a hole in one of
/// them and the other keeps loading it, in exactly the shape of the hole that
/// was just closed. So the test is parameterised over the vocabulary ITSELF.
/// A name added to `CredentialShapedName.names` is covered here the moment it
/// is added, by construction, and a second copy of the list cannot pass.
@Suite
struct ASharedVocabularyDecidesBothReadersTests {

    static let sentinel = "journey-literal-secret-value-not-a-real-key"

    private func refusal(loading text: String) -> Configuration.Invalid? {
        do {
            _ = try Configuration.read(source: text)
            return nil
        } catch {
            return error
        }
    }

    /// The vocabulary as a sorted list, so a failure names which member broke
    /// rather than a set iteration order nobody can reproduce.
    static let vocabulary = CredentialShapedName.names.sorted()

    @Test(arguments: vocabulary)
    func `every name in the vocabulary is refused in a provider's URL`(_ name: String) {
        let refused = refusal(loading: """
        [provider.p]
        base_url = "https://host/v1?\(name)=\(Self.sentinel)"
        kind = "openai_compatible"
        """)
        #expect(refused == .urlCarriesASecret(table: "provider.p", key: "base_url"),
                "\(name) is in the shared vocabulary and the URL reader admitted it")
    }

    @Test(arguments: vocabulary)
    func `every name in the vocabulary is refused in a row's environment`(_ name: String) {
        let refused = refusal(loading: """
        [cli.x]
        executable = "/bin/sh"
        args = ["-c", "true", "{task}"]
        task_delivery = "argv"

        [cli.x.env]
        \(name) = "\(Self.sentinel)"
        """)
        #expect(refused == .environmentCarriesASecret(
            table: "cli.x.env", key: name,
            instead: CredentialShapedName.theCredentialPair(naming: name)),
                "\(name) is in the shared vocabulary and the environment reader admitted it")
    }

    /// The vocabulary and the protected list are different rules about the same
    /// namespace, and a name in both would mean the refusal a user gets depends
    /// on which check runs first. None collide today; this is what says so when
    /// one is added.
    @Test(arguments: vocabulary)
    func `no name in the vocabulary is also a protected key`(_ name: String) {
        #expect(!ChildEnvironment.isProtected(name.uppercased()),
                "\(name) would earn two different refusals")
    }
}
