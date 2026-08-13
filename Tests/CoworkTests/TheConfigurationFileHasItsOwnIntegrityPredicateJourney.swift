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

    @Test(arguments: ["the configuration file", "the configuration directory",
                      "an ancestor in the walk"])
    func `an ACL granting another party is refused wherever it sits`(object: String) throws {
        // CLAUSE 6 COVERS EVERY OBJECT IN THE WALK, the configuration directory,
        // the configuration file AND the credential file — and `.env` is the
        // only one of the four staged next door. In every arm here the MODE is
        // impeccable, so nothing but ACL inspection can see the grant, and the
        // grant hands another account exactly the authority the modes are
        // checked for.
        #expect(canaryIsAbsent)
        var environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        try stage.plantCredential()

        switch object {
        case "the configuration file":
            try stage.giveTheACL("group:everyone allow write",
                                 to: environment["COWORK_CONFIG"] ?? "")
        case "the configuration directory":
            try stage.giveTheACL("group:everyone allow write,delete_child", to: stage.root.path)
        default:
            // The station moves one level down so the grant sits on a component
            // of the WALK rather than on the directory holding the
            // configuration.
            let ancestor = stage.root.appendingPathComponent("acl-ancestor")
            let station = ancestor.appendingPathComponent("station")
            try FileManager.default.createDirectory(at: station,
                                                    withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                                  ofItemAtPath: ancestor.path)
            try FileManager.default.copyItem(
                at: URL(fileURLWithPath: environment["COWORK_CONFIG"] ?? ""),
                to: station.appendingPathComponent("config.toml"))
            try FileManager.default.copyItem(at: stage.credentialFile,
                                             to: station.appendingPathComponent(".env"))
            try stage.giveTheACL("group:everyone allow write,delete_child", to: ancestor.path)
            environment["COWORK_CONFIG"] = station.appendingPathComponent("config.toml").path
        }

        #expect(try handshakeAnswered(in: environment) == false, """
        cowork served with an extended ACL granting `everyone` write on \(object). Every mode \
        bit is impeccable, so the grant is the only thing wrong — and clause 6 covers every \
        object in the walk, not only `.env`.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a deny-only ACL on the configuration directory is permitted`() throws {
        // THE MEASUREMENT THAT OVERTURNED ROUND FIVE, on the kind of object it
        // was measured on. A default macOS home carries exactly one entry —
        // `group:everyone deny delete` — and it is a DIRECTORY entry, so a rule
        // refusing every extended ACL would refuse `~/.cowork`'s own parent for
        // an entry that makes it safer. The credential file's deny arm lives
        // next door; this is the one the default installation depends on.
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        try stage.plantCredential()
        try stage.giveTheACL("group:everyone deny delete", to: stage.root.path)

        #expect(try handshakeAnswered(in: environment), """
        cowork refused a configuration directory carrying exactly the ACL entry a stock macOS \
        home carries. A deny entry removes authority rather than conferring it.
        """)
        #expect(canaryIsAbsent)
    }

    /// A `config.toml` THIS ACCOUNT DOES NOT OWN, staged without root.
    ///
    /// A hard link to a root-owned file already on the machine. macOS applies no
    /// protected-hardlinks restriction, so an unprivileged account can give an
    /// inode it does not own a second name in a directory it does — which is the
    /// only way to stage foreign ownership here without `sudo`. `.env`'s own
    /// ownership arm next door is staged exactly this way.
    ///
    /// WORLD-READABLE on purpose, and that is what makes the arm about
    /// OWNERSHIP. A mode-0600 root-owned file is refused at the `open`, before
    /// ownership is ever compared, so an arm resting on one would pass against a
    /// build that had no ownership rule here at all.
    private func linkAConfigurationOwnedByRoot(to destination: URL) throws -> String {
        // Shipped, root-owned, world-readable, group- and other-unwritable, and
        // holding nothing sensitive. Several of them because a machine may be
        // missing any one — never a key file, and never `/etc/master.passwd`.
        let candidates = ["/etc/hosts", "/etc/services", "/etc/shells"]
        for source in candidates {
            var facts = stat()
            guard lstat(source, &facts) == 0,
                  (facts.st_mode & S_IFMT) == S_IFREG,
                  facts.st_uid == 0, facts.st_uid != geteuid(),
                  facts.st_mode & S_IROTH != 0,
                  facts.st_mode & (S_IWGRP | S_IWOTH) == 0 else { continue }
            try? FileManager.default.removeItem(at: destination)
            guard link(source, destination.path) == 0 else { continue }
            return source
        }
        throw CredentialStagingFault.cannotStageForeignOwnership(
            "none of \(candidates) is a root-owned, world-readable, group- and "
                + "other-unwritable regular file this account can hard-link, so a configuration "
                + "owned by another account cannot be staged on this machine without root")
    }

    @Test func `a configuration owned by another account is refused for its ownership`() throws {
        // THE ASYMMETRY THIS FILE DECIDES TWICE, at the one object where its two
        // halves disagree. A root-owned ANCESTOR is admitted — `establish` takes
        // `st_uid == 0 || st_uid == geteuid()`, because nobody in ADR 002's
        // threat model can rename a root-owned directory's entries — and so is a
        // root-owned symlink COMPONENT, for that same reason. The
        // configuration's own BYTES are held to effective-UID ownership ALONE,
        // and in the strict form that is a decision rather than an omission: a
        // file this account cannot rewrite, and cannot recover by restoring
        // trusted contents into a fresh inode, still decides which backends
        // exist and which credentials are referenced before any tool is served.
        //
        // Admitting uid 0 here erases that decision silently. The file loads,
        // the server starts, and nothing anywhere says cowork is serving a
        // configuration its own account can neither correct nor replace.
        #expect(canaryIsAbsent)
        let station = stage.root.appendingPathComponent("owned-by-root")
        try FileManager.default.createDirectory(at: station, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o755])
        let working = stage.root.appendingPathComponent("cwd")
        try FileManager.default.createDirectory(at: working, withIntermediateDirectories: true)
        let configuration = station.appendingPathComponent("config.toml")
        let source = try linkAConfigurationOwnedByRoot(to: configuration)

        // ANTI-VACUITY, three ways, because each of them is a way this arm could
        // pass while establishing nothing. The object really is owned by another
        // account; this account really can open it, so the walk reaches the
        // ownership question at all; and the DIRECTORY holding it is this
        // account's own, so the refusal cannot be the walk's `mutableAncestor`
        // arriving first wearing this one's clothes.
        var planted = stat()
        #expect(lstat(configuration.path, &planted) == 0 && planted.st_uid == 0, """
        \(configuration.path), hard-linked from \(source), is not owned by uid 0 on this \
        machine, so this arm is about a different question entirely.
        """)
        #expect(FileManager.default.isReadableFile(atPath: configuration.path), """
        this account cannot read \(configuration.path), so cowork refuses it at the open and \
        this arm would pass against a build that never compares ownership at all.
        """)
        var holder = stat()
        #expect(lstat(station.path, &holder) == 0 && holder.st_uid == geteuid(), """
        the directory holding the configuration is not owned by this account, so the walk \
        refuses it before the file's own ownership is ever asked about.
        """)

        let outcome = try conversing(in: working.path, [{ _ in .initialize }],
                                     environment: ["COWORK_CONFIG": configuration.path,
                                                   "COWORK_RECORDS": stage.path("dispatches")])

        #expect(outcome.replies[1] == nil, """
        cowork served on a configuration owned by uid 0. This account cannot rewrite that file \
        and cannot restore trusted contents into a fresh inode at that name, and the file \
        decides which backends exist and which credentials are referenced before any tool is \
        served.
        """)
        // THE REASON, and not merely the refusal — the distinction is the whole
        // arm. A build that admits a root-owned configuration goes on to read
        // the linked file and refuses it a step later for not being TOML: same
        // exit, same silence from a client, and an assertion that only said "it
        // did not serve" would be green against exactly the change this exists
        // to catch.
        #expect(outcome.standardError.contains(
            "owned by uid 0 rather than by the account cowork runs as"), """
        cowork refused, and not for its OWNERSHIP. It said: \
        \(outcome.standardError.prefix(500))
        """)
        #expect(outcome.exitStatus == 78, """
        a configuration refusal is `EX_CONFIG`, so an operator's fix is in the same place \
        whatever was wrong with the file. This one ended \
        \(String(describing: outcome.exitStatus)).
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end credential.source.the_configuration_file_has_its_own_integrity_predicate
