//: @use-case:credential.source.a_symlink_is_followed_when_nobody_can_retarget_it
import Foundation
import Testing

/// The journey for
/// `credential.source.a_symlink_is_followed_when_nobody_can_retarget_it`.
///
/// **The rule this pins replaced one that was wrong.** ADR 032 clause 5 first
/// said every component is opened `O_NOFOLLOW`, so a symlink anywhere in the
/// path was refused. Measured on macOS on 2026-08-08:
///
/// ```
///   /var  -> private/var     root-owned symlink, in a root-owned /
///   /tmp  -> private/tmp     the same
///   /etc  -> private/etc     the same
/// ```
///
/// That rule refuses the platform's own standard layout — including
/// `/var/folders/…`, where every temporary directory on the machine lives. And
/// symlink-ness was never the property that mattered: what a walk needs is that
/// nobody in scope can decide which object a name denotes, which is exactly the
/// mutation-safety test round four established for directories.
///
/// ```
///   A SYMLINK COMPONENT IS FOLLOWED
///     when neither the link nor the directory HOLDING it can be retargeted
///     by an in-scope attacker (ADR 002's threat model)
///   AND THE WALK CONTINUES FROM THE TARGET under the same rules — so a safe
///     link into an exposed directory is still refused
///   OTHERWISE IT IS REFUSED
/// ```
///
/// A root-owned link in a root-owned directory is safe precisely because no
/// in-scope attacker can rename its entries — the same reason a root-owned
/// prefix has always been acceptable.
@Suite
struct ASymlinkIsFollowedWhenNobodyCanRetargetItJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A directory of the given mode, under the stage.
    private func directory(_ name: String, mode: Int) throws -> URL {
        let made = stage.root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: mode])
        try FileManager.default.setAttributes([.posixPermissions: mode],
                                              ofItemAtPath: made.path)
        return made
    }

    /// A complete, impeccable station — configuration and a mode-0600 `.env`
    /// beside it — written into `directory`. Every arm below uses this same
    /// station, so the only thing that ever differs is the NAME cowork is given
    /// for it.
    @discardableResult
    private func station(in directory: URL) throws -> [String: String] {
        try """
        [provider.omlx]
        base_url = "http://127.0.0.1:\(CredentialSource.unreachablePort)"
        kind = "openai_compatible"
        credential = "env:\(CredentialPayload.reference)"
        """.write(to: directory.appendingPathComponent("config.toml"), atomically: true,
                  encoding: .utf8)
        guard FileManager.default.createFile(
            atPath: directory.appendingPathComponent(".env").path,
            contents: Data("\(CredentialPayload.reference)=\(CredentialPayload.fromFile)\n".utf8),
            attributes: [.posixPermissions: 0o600]) else {
            throw CredentialStagingFault.couldNotPlant(directory.path)
        }
        return ["COWORK_CONFIG": directory.appendingPathComponent("config.toml").path,
                "COWORK_RECORDS": stage.root.appendingPathComponent("dispatches").path]
    }

    @Test func `a root-owned symlink ancestor is followed`() throws {
        // The station every other journey in this repository uses, named the way
        // it has always been named. Under the first draft of clause 5 this was
        // refused, and 161 journey files went with it.
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        try stage.plantCredential()

        // Anti-vacuity, and it is the whole point of the arm: if this station
        // does NOT reach the disk through a symlink, serving it proves nothing
        // about symlink ancestors.
        let path = environment["COWORK_CONFIG"] ?? ""
        #expect(path.hasPrefix("/var/"), """
        this machine's temporary directory is not under `/var`, so this station has no symlinked \
        ancestor and this arm proves nothing: \(path)
        """)
        var link = stat()
        #expect(lstat("/var", &link) == 0 && link.st_mode & S_IFMT == S_IFLNK, """
        `/var` is not a symlink on this machine, so this arm proves nothing.
        """)
        #expect(link.st_uid == 0, """
        `/var` is not root-owned on this machine, so this arm is about a different question \
        entirely.
        """)

        #expect(try handshakeAnswered(in: environment), """
        cowork refused a configuration under `/var/folders/…`, which reaches the disk through \
        the root-owned `/var` symlink. No in-scope attacker can retarget it — refusing here \
        refuses the platform's own standard layout, and every temporary directory on the machine.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a symlink nobody else can retarget is followed`() throws {
        #expect(canaryIsAbsent)
        let holder = try directory("private-holder", mode: 0o755)
        let target = try directory("target-station", mode: 0o755)
        var environment = try station(in: target)
        try FileManager.default.createSymbolicLink(
            at: holder.appendingPathComponent("station"), withDestinationURL: target)
        environment["COWORK_CONFIG"] = holder.appendingPathComponent("station/config.toml").path

        #expect(try handshakeAnswered(in: environment), """
        cowork refused a symlink component sitting in a directory no other account can write. \
        Symlink-ness is not the property that matters — being able to choose which object a \
        name denotes is, and nobody in scope can.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a symlink another account can retarget is refused`() throws {
        // IDENTICAL to the arm above but for one mode bit on the directory
        // holding the link. Another account can replace that entry, so the name
        // `station` denotes whatever they last pointed it at — and the target
        // they choose can be a perfectly private, perfectly valid station of
        // their own.
        #expect(canaryIsAbsent)
        let holder = try directory("exposed-holder", mode: 0o777)
        let target = try directory("target-station", mode: 0o755)
        var environment = try station(in: target)
        try FileManager.default.createSymbolicLink(
            at: holder.appendingPathComponent("station"), withDestinationURL: target)
        environment["COWORK_CONFIG"] = holder.appendingPathComponent("station/config.toml").path

        #expect(try handshakeAnswered(in: environment) == false, """
        cowork served through a symlink held in a world-writable directory. The link itself is \
        impeccable and the station it points at is impeccable; what is not is that another \
        account decides which station that is.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `the walk continues from the target under the same rules`() throws {
        // The half a naive fix would miss: the link is safe, its holder is safe,
        // and the directory the target lives in is not. A walk that stopped
        // checking once it had followed a trustworthy link would accept this.
        #expect(canaryIsAbsent)
        let holder = try directory("private-holder", mode: 0o755)
        let exposed = try directory("exposed-parent", mode: 0o777)
        let target = exposed.appendingPathComponent("station")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o755])
        var environment = try station(in: target)
        try FileManager.default.createSymbolicLink(
            at: holder.appendingPathComponent("station"), withDestinationURL: target)
        environment["COWORK_CONFIG"] = holder.appendingPathComponent("station/config.toml").path

        #expect(try handshakeAnswered(in: environment) == false, """
        cowork followed a trustworthy link and then stopped asking. The target's own parent is \
        world-writable, so the station the link resolves to can be renamed away and replaced by \
        another account — the walk continues from the target under the same rules, or the rules \
        end at the first link.
        """)
        #expect(canaryIsAbsent)
    }

    // MARK: How many links is too many

    /// How many links this walk follows, as the walk itself counts them: the
    /// counter is incremented on each symlink component BEFORE the bound is
    /// compared, so a chain of exactly this many is followed and one more is
    /// refused.
    private static let linkCeiling = 64

    /// A station reached through a chain of exactly `links` relative symlinks,
    /// all of them held in one directory no other account can write.
    ///
    /// `hop-1 -> hop-2 -> … -> hop-n -> station`, so the walk resolves `links`
    /// symlink components and then one ordinary directory holding the
    /// configuration and its `.env`.
    ///
    /// RELATIVE and same-directory deliberately. An absolute target restarts the
    /// walk from `/` and the whole prefix is resolved again, so the number of
    /// links a fixture stages would not be the number of hops cowork counts —
    /// and an arm about a boundary whose fixture cannot say which side of it it
    /// is on establishes nothing at all.
    ///
    /// THE PREFIX IS TAKEN PHYSICALLY, for the same reason, and it was measured
    /// rather than reasoned: every other station in this repository is named
    /// through `/var/folders/…`, and `/var` is itself a link. A chain of 64
    /// staged under that name is 65 hops to the walk, and the arm below read as
    /// a defect in cowork the first time it ran. Resolving the prefix once, here,
    /// is what makes `links` the whole count — and it costs this suite nothing,
    /// because the arm that proves a symlinked ancestor IS followed is the first
    /// one in the file and names the ordinary path on purpose.
    ///
    /// `realpath(3)` and not `resolvingSymlinksInPath()`. Measured the same way:
    /// Foundation resolves `/var/folders/…` to `/private/var/folders/…` and then
    /// strips the `/private` back off, so it returns the symlinked name it was
    /// given and the fixture was still one hop out.
    private func chained(_ links: Int, named name: String) throws -> [String: String] {
        let holder = try directory("chain-\(name)", mode: 0o755)
        let target = holder.appendingPathComponent("station")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o755])
        var environment = try station(in: target)
        for hop in 1...links {
            try FileManager.default.createSymbolicLink(
                atPath: holder.appendingPathComponent("hop-\(hop)").path,
                withDestinationPath: hop == links ? "station" : "hop-\(hop + 1)")
        }
        var resolved = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard realpath(holder.path, &resolved) != nil else {
            throw CredentialStagingFault.couldNotPlant(holder.path)
        }
        environment["COWORK_CONFIG"] = URL(fileURLWithPath: String(cString: resolved))
            .appendingPathComponent("hop-1/config.toml").path
        return environment
    }

    @Test func `a chain of exactly the last permitted length is followed`() throws {
        // THE BOUNDARY, from the side a build only just holds. Every other arm
        // in this suite resolves ONE link, so all of them pass against a ceiling
        // set anywhere at all — at 64, at 63, at 5 — and none of them can see a
        // build that stops one hop early. This is the single length at which
        // "how many is too many" is observable from outside.
        //
        // A build one off here refuses a configuration it has always accepted
        // and says only that the path "resolves through more symlinks than
        // cowork will follow", which is a sentence that is false about the file
        // in front of it.
        #expect(canaryIsAbsent)
        let environment = try chained(Self.linkCeiling, named: "at-the-bound")

        #expect(try handshakeAnswered(in: environment), """
        cowork refused a station reached through exactly \(Self.linkCeiling) links, which is the \
        longest chain this walk follows. Every link is this account's own and every one of them \
        sits in a directory no other account can write, so nothing in ADR 002's threat model can \
        choose which object any of these names denotes.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a chain one link past the bound is refused`() throws {
        // WITHOUT THIS THE ARM ABOVE IS NOT ABOUT A BOUNDARY. A build that
        // followed links for ever passes it, and a walk with no ceiling never
        // returns from a link that points at itself. Pinning the ceiling from
        // above is what makes the length above the LAST PERMITTED one rather
        // than merely a length that happens to work.
        #expect(canaryIsAbsent)
        let environment = try chained(Self.linkCeiling + 1, named: "past-the-bound")

        #expect(try handshakeAnswered(in: environment) == false, """
        cowork followed a chain of \(Self.linkCeiling + 1) links. Every hop is another name \
        somebody could have made mean something else, and a walk with no ceiling has no answer \
        to a link that points back at itself.
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end credential.source.a_symlink_is_followed_when_nobody_can_retarget_it
