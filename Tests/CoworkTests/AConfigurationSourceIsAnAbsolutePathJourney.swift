//: @use-case:credential.source.a_configuration_source_is_an_absolute_path
import Foundation
import Testing

/// A name for the configuration that is not a configuration source, and the
/// reason it is refused BY NAME rather than defended against.
enum NotASource: String, CaseIterable, Sendable {
    /// Round three spent four findings on attacks that all begin with a
    /// configuration path whose earlier components another account can
    /// redirect. `..` is refused rather than given backtracking semantics,
    /// because backtracking is how a walk leaves the namespace it verified.
    case aDotDotComponent
    /// A symlinked configuration would put the configuration's BYTES outside
    /// the directory whose trust justifies the boundary — and `.env` is opened
    /// relative to THAT directory, so the two would no longer be siblings.
    ///
    /// **This is the FINAL component and it is a different rule from the
    /// ancestors.** The corrected clause 5 follows a symlink ANCESTOR when
    /// nobody in scope can retarget it, and
    /// `ASymlinkIsFollowedWhenNobodyCanRetargetItJourney` pins that. The reason
    /// the last component stays refused by name is not symlink-ness — it is
    /// that a credential file is defined as the configuration's SIBLING, and a
    /// linked configuration has two directories with a claim to be that.
    case aSymlinkedConfiguration
    /// A stream has no sibling directory to hold a credential file. Refused
    /// rather than given an invented credential root.
    case aStream
    /// The cheap obvious case, kept as a name check and no longer claiming to
    /// prove separation.
    case aConfigurationCalledDotEnv
    /// A relative path has no anchor this design can name, and two
    /// implementations would pick different ones.
    case aRelativePath

    var why: String {
        switch self {
        case .aDotDotComponent: "a path with a `..` component"
        case .aSymlinkedConfiguration: "a configuration that is a symlink"
        case .aStream: "a stream rather than a regular file"
        case .aConfigurationCalledDotEnv: "a configuration whose basename is `.env`"
        case .aRelativePath: "a relative path"
        }
    }
}

/// The journey for `credential.source.a_configuration_source_is_an_absolute_path`.
///
/// Clause 5, and it is the cheapest of the design's decisions: say what a
/// configuration source IS and refuse the rest by name, rather than defending
/// four attacks separately.
///
/// ```
///   A CONFIGURATION SOURCE IS
///     an ABSOLUTE path, walked from a descriptor for `/`
///     no `..`, no empty and no `.` components
///     every component MUTATION-SAFE — a symlink component is followed when
///       neither it nor the directory holding it can be retargeted by an
///       in-scope attacker, and the walk continues from the target
///     ending in a directory the effective UID owns and no other party can
///       mutate, holding a REGULAR FILE that is not itself a link
/// ```
///
/// **Every arm is staged so that a lenient build would SUCCEED.** The `..` path
/// names a real, valid configuration; the symlink points at one; `.env` holds
/// one. A refusal therefore means the rule fired, rather than that cowork could
/// not find the file — which is the failure mode a careless fixture would hide.
@Suite
struct AConfigurationSourceIsAnAbsolutePathJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `an ordinary absolute path is served`() throws {
        // The control. Without it every arm below passes on a build that
        // refuses every configuration ever written.
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        try stage.plantCredential()

        #expect(try handshakeAnswered(in: environment), """
        cowork refused an absolute path, under a directory it owns, holding a regular file — \
        which is the default installation's own shape.
        """)
        #expect(canaryIsAbsent)
    }

    @Test(arguments: NotASource.allCases)
    func `a name that is not a configuration source is refused`(source: NotASource) throws {
        #expect(canaryIsAbsent)
        var environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        try stage.plantCredential()
        let original = environment["COWORK_CONFIG"] ?? ""
        var cleanUp: (() -> Void)?
        defer { cleanUp?() }

        switch source {
        case .aDotDotComponent:
            // Built as a STRING, because `URL` standardises `..` away and a
            // fixture that arrived pre-normalised would test nothing.
            let directory = stage.root.lastPathComponent
            environment["COWORK_CONFIG"] = stage.root.deletingLastPathComponent().path
                + "/\(directory)/../\(directory)/config.toml"
        case .aSymlinkedConfiguration:
            let link = stage.root.appendingPathComponent("config-by-another-name.toml")
            try FileManager.default.createSymbolicLink(
                at: link, withDestinationURL: URL(fileURLWithPath: original))
            environment["COWORK_CONFIG"] = link.path
        case .aStream:
            // `/dev/null` rather than `/dev/stdin`: a build that read the
            // configuration off ITS OWN standard input would consume the
            // client's handshake, and this suite could not tell that apart from
            // a refusal. An empty character device is the honest fixture — a
            // lenient build reads no backends and serves happily.
            environment["COWORK_CONFIG"] = "/dev/null"
        case .aConfigurationCalledDotEnv:
            environment = try stage.credentialStation(port: CredentialSource.unreachablePort,
                                                      configurationNamed: ".env")
        case .aRelativePath:
            // Staged in cowork's own working directory, so a build that
            // resolved a relative path against its cwd would find a perfectly
            // valid file and serve. Anything less would be a refusal about a
            // file that was never there.
            let name = "cowork-red-relative-\(UUID().uuidString).toml"
            let here = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent(name)
            try FileManager.default.copyItem(at: URL(fileURLWithPath: original), to: here)
            cleanUp = { try? FileManager.default.removeItem(at: here) }
            #expect(FileManager.default.fileExists(atPath: here.path), """
            the relative fixture could not be staged in cowork's working directory, so a refusal \
            here would prove nothing.
            """)
            environment["COWORK_CONFIG"] = name
        }

        #expect(try handshakeAnswered(in: environment) == false, """
        cowork served a session on \(source.why). A configuration source is stated and \
        everything else is refused BY NAME, before the file is parsed — the boundary that \
        justifies opening `.env` beside it is the walk this path never took.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a credential file that is the configuration's own inode is refused`() throws {
        // Clause 9. Two hard links give one inode two non-symlink basenames, so
        // a basename that is not `.env` establishes nothing. The invariant is
        // OBJECT IDENTITY: cowork keeps the configuration's `(st_dev, st_ino)`
        // and refuses before parsing when a successfully opened `.env` matches.
        //
        // The word matters here and it is what gives this arm teeth. A build
        // that never compares identities reaches the parser and answers
        // `malformed`, because a TOML table header is not an assignment. Only a
        // build that checks BEFORE parsing can answer about trust.
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        stage.removeCredentialFile()

        let answer = try credentialDispatchAfterPlanting({
            try self.stage.plantCredentialHardLinkedToConfiguration(environment)
        }, in: environment)

        #expect(answer.planting == nil, "\(String(describing: answer.planting))")
        #expect(answer.reply.isError, """
        a `.env` that IS the configuration file resolved a credential: \
        \(answer.reply.text.prefix(400))
        """)
        #expect(outcomesNamed(in: answer.reply.text) == [CredentialSource.untrusted], """
        the configuration's own inode, reached under a second name, answered \
        \(outcomesNamed(in: answer.reply.text)). `malformed` here means the identity check never \
        happened and the parser is what refused: \(answer.reply.text.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end credential.source.a_configuration_source_is_an_absolute_path
