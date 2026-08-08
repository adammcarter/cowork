//: @use-case:credential.source.the_configuration_file_has_its_own_integrity_predicate
import Foundation
import Testing

/// The journey for
/// `credential.source.the_configuration_file_has_its_own_integrity_predicate`.
///
/// Round four, finding 2. Version four of the design protected `config.toml`'s
/// directory ENTRY and said nothing about its BYTES — and with group and other
/// search permitted on the directory, which the same round asked for, a
/// mode-0666 `config.toml` is writable by another account. Configuration decides
/// which backends exist and which credentials are referenced before any tool is
/// served, so that is not a smaller hole than the credential file's.
///
/// ```
///   THE CONFIGURATION FILE, on the descriptor its bytes come from
///     regular file · final symlink refused · effective UID owns it ·
///     owner read present · NO GROUP OR OTHER WRITE · no ACL granting
///
///   GROUP AND OTHER READ REMAIN PERMITTED
///     confidentiality of configuration is a separate question from
///     integrity of it, and this predicate is integrity
///
///   THE DIRECTORY, at start-up and at every resolution
///     no group or other MUTATION bit — write decides which inode `.env`
///     names — while group or other read and search are permitted, because a
///     mode-0755 project directory holding private files is not the threat
/// ```
///
/// The asymmetry is the whole row. A suite that only proved refusals would pass
/// on a build that refused every mode but 0600 and made custom locations
/// unusable for no security gain.
@Suite
struct TheConfigurationFileHasItsOwnIntegrityPredicateJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test(arguments: [0o666, 0o662, 0o620, 0o646, 0o606])
    func `a configuration another party can write is refused`(mode: Int) throws {
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        try stage.plantCredential()
        try stage.setConfigurationMode(mode, environment)

        #expect(try handshakeAnswered(in: environment) == false, """
        cowork served on a configuration at mode 0\(String(mode, radix: 8)), which another \
        account can rewrite. It decides which backends exist and which credentials are \
        referenced, before any tool is served.
        """)
        #expect(canaryIsAbsent)
    }

    @Test(arguments: [0o600, 0o400, 0o644, 0o640, 0o604])
    func `a configuration another party can read is served`(mode: Int) throws {
        // Deliberate, and stated rather than implied: this predicate is
        // INTEGRITY. A configuration holds references and never values (ADR 006
        // clause 1), so a readable one leaks a pointer and not a secret.
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        try stage.plantCredential()
        try stage.setConfigurationMode(mode, environment)

        #expect(try handshakeAnswered(in: environment), """
        cowork refused a configuration at mode 0\(String(mode, radix: 8)). No other party can \
        WRITE it, and confidentiality of configuration is a separate policy from integrity of it.
        """)
        #expect(canaryIsAbsent)
    }

    @Test(arguments: [0o777, 0o775, 0o757, 0o707])
    func `a directory another party can mutate is refused`(mode: Int) throws {
        // Write — and therefore create, rename and delete — is the capability
        // that decides which inode the name `.env` denotes. Protecting the file
        // alone protects bytes whose NAME somebody else chooses.
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        try stage.plantCredential()
        try stage.setDirectoryMode(mode)
        defer { try? stage.setDirectoryMode(0o755) }

        #expect(try handshakeAnswered(in: environment) == false, """
        cowork served with its configuration directory at mode 0\(String(mode, radix: 8)). \
        Another account can rename `.env` there, and `O_NOFOLLOW` on the last component answers \
        a different question entirely.
        """)
        #expect(canaryIsAbsent)
    }

    @Test(arguments: [0o755, 0o750, 0o705, 0o700])
    func `a directory another party can only read or search is served`(mode: Int) throws {
        // Round three, finding 10: a mode-0755 project directory holding private
        // files is not the threat, and refusing it would make custom locations
        // unusable for no security gain.
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        try stage.plantCredential()
        try stage.setDirectoryMode(mode)
        defer { try? stage.setDirectoryMode(0o755) }

        #expect(try handshakeAnswered(in: environment), """
        cowork refused a configuration directory at mode 0\(String(mode, radix: 8)), which no \
        other party can mutate.
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end credential.source.the_configuration_file_has_its_own_integrity_predicate
