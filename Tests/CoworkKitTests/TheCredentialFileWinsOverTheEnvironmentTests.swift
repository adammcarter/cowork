import Foundation
import Testing

@testable import CoworkKit

/// The file a person wrote beats what a launcher exported.
///
/// This order was the other way round until 2026-09-03, and the exposure ADR
/// 032 clause 2 accepted came due: a key set once with `launchctl setenv`, in no
/// shell profile and so invisible to anyone reading their dotfiles, shadowed the
/// working key its owner had deliberately put in the credential file. Every
/// dispatch on that row failed with the harness's own "the provided API key is
/// invalid", which names the environment variable and therefore reads as the
/// file being wrong. Two sessions measured it independently before the cause was
/// found.
///
/// A stale-but-valid export is the worse shape of the same bug and the reason
/// the order had to move rather than gain a warning: it authorises against the
/// wrong account and produces no rejection anywhere to reveal it.
@Suite
struct TheCredentialFileWinsOverTheEnvironmentTests {
    private let name = "AN_EXAMPLE_KEY"
    private var reference: CredentialReference {
        CredentialReference(configValue: "env:\(name)")!
    }

    /// A 0600 file beside a configuration, holding what the test says.
    private func fileHolding(_ lines: String) throws -> (CredentialFile, URL) {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cowork-credential-order-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let configuration = directory.appendingPathComponent("config.toml")
        try "".write(to: configuration, atomically: true, encoding: .utf8)
        let env = directory.appendingPathComponent(".env")
        try lines.write(to: env, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: env.path)
        let source = try ConfigurationSource.acquire(at: configuration.path)
        return (CredentialFile(besides: source), directory)
    }

    private func resolved(file: CredentialFile?, exported: [String: String]) -> ResolvedCredentials {
        ResolvedCredentials(launch: EnvironmentCredentials(environment: exported), file: file)
    }

    /// **The measured bug.** Both sources carry the name and they disagree.
    @Test func `the file answers when the environment carries a different value`() throws {
        let (file, directory) = try fileHolding("\(name)=written-on-purpose\n")
        defer { try? FileManager.default.removeItem(at: directory) }

        let answer = try resolved(file: file,
                                  exported: [name: "exported-years-ago"]).value(of: reference)

        #expect(answer == "written-on-purpose", """
            the environment shadowed the file. A key a launcher exported once, invisible in every \
            dotfile, beats the one its owner deliberately wrote down — and where the stale value \
            is still VALID, nothing rejects it and nothing reveals it.
            """)
    }

    /// The fallback is kept, and it is not decoration: a machine with no
    /// credential file, a container, or a one-off run with a variable in front
    /// of the command all resolve through it.
    @Test func `the environment still answers for a name the file does not carry`() throws {
        let (file, directory) = try fileHolding("SOMETHING_ELSE=other\n")
        defer { try? FileManager.default.removeItem(at: directory) }

        let answer = try resolved(file: file, exported: [name: "from-the-launcher"])
            .value(of: reference)

        #expect(answer == "from-the-launcher", """
            reversing the order removed the fallback rather than the override, which breaks every \
            machine that has no credential file at all
            """)
    }

    @Test func `the environment answers when there is no file beside the configuration`() throws {
        let answer = try resolved(file: nil, exported: [name: "from-the-launcher"])
            .value(of: reference)

        #expect(answer == "from-the-launcher", "\(answer ?? "nil")")
    }

    @Test func `a name in neither source resolves to nothing`() throws {
        let (file, directory) = try fileHolding("SOMETHING_ELSE=other\n")
        defer { try? FileManager.default.removeItem(at: directory) }

        #expect(try resolved(file: file, exported: [:]).value(of: reference) == nil)
    }

    /// An empty value is not a credential in either source, and an empty one in
    /// the file must not shadow a real one in the environment — that would be
    /// this same bug pointing the other way.
    @Test func `an empty value in the file does not shadow the environment`() throws {
        let (file, directory) = try fileHolding("\(name)=\n")
        defer { try? FileManager.default.removeItem(at: directory) }

        let answer = try resolved(file: file, exported: [name: "from-the-launcher"])
            .value(of: reference)

        #expect(answer == "from-the-launcher", """
            an empty line is a name with nothing behind it, never a credential, so it cannot be \
            allowed to win: \(answer ?? "nil")
            """)
    }

    /// A file that exists and cannot be trusted is a DIFFERENT answer from one
    /// carrying nothing. Falling through to the environment here would turn
    /// "your credential file is wrong" into a run against whatever was exported,
    /// which is the failure this whole order exists to stop.
    @Test func `an untrusted file faults rather than falling through`() throws {
        let (file, directory) = try fileHolding("\(name)=written-on-purpose\n")
        defer { try? FileManager.default.removeItem(at: directory) }
        // Group-readable: the trust predicate forbids any bit beyond the owner's.
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o644],
            ofItemAtPath: directory.appendingPathComponent(".env").path)

        #expect(throws: CredentialFault.self) {
            try self.resolved(file: file, exported: [self.name: "from-the-launcher"])
                .value(of: self.reference)
        }
    }
}
