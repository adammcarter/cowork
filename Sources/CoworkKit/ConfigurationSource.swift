import Darwin
import Foundation

/// Whether an object carries an extended ACL entry that GRANTS a right to a
/// party other than the effective UID (ADR 032 clause 6).
///
/// **A deny entry is not a grant, and that is a measurement rather than a
/// preference.** Round five of the design proposed refusing any extended ACL at
/// all as the exact, testable rule. Measured on macOS on 2026-08-08, the default
/// home directory carries exactly one entry — `group:everyone deny delete` — so
/// that rule would refuse the default installation over an entry that makes it
/// safer. The rule is therefore narrower and exact: refuse an entry that confers
/// authority, permit one that removes it.
///
/// Read through `acl_to_text`, which renders one entry per line as
/// `tag:uuid:name:id:allow|deny:perms`. An entry this build cannot read is
/// treated as a grant: a checker that vouched for something it did not
/// understand would be stating what it has not established.
enum GrantingACL {
    enum Verdict: Equatable {
        /// No extended ACL, or none that confers anything on anybody else.
        case confersNothing
        case grantsAnother
        /// The look itself failed. Distinct from `grantsAnother` because "I
        /// could not inspect it" and "it hands somebody else a right" are
        /// different claims and only one of them is about the object.
        case uninspectable(Int32)
    }

    /// Asked on the descriptor the object's own bytes come from, never on a
    /// pathname — the whole reason the descriptor is held (clause 11).
    static func on(_ descriptor: Int32) -> Verdict {
        guard let acl = acl_get_fd_np(descriptor, ACL_TYPE_EXTENDED) else {
            // `ENOENT` is how this platform says "this object carries no
            // extended ACL", which is the ordinary case and not a failed look.
            return errno == ENOENT ? .confersNothing : .uninspectable(errno)
        }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        var length = ssize_t(0)
        guard let rendered = acl_to_text(acl, &length) else { return .uninspectable(errno) }
        defer { acl_free(UnsafeMutableRawPointer(rendered)) }
        return reading(String(cString: rendered))
    }

    static func reading(_ text: String) -> Verdict {
        let mine = String(geteuid())
        for line in text.split(separator: "\n") {
            guard !line.hasPrefix("!#acl") else { continue }
            let fields = line.split(separator: ":", omittingEmptySubsequences: false)
                .map(String.init)
            guard let decision = fields.firstIndex(where: { $0 == "allow" || $0 == "deny" })
            else { return .grantsAnother }
            guard fields[decision] == "allow" else { continue }
            // An `allow` naming the effective UID itself confers nothing on
            // ANOTHER party, which is what the clause is about. Anything else —
            // a group, another user, a shape this reader cannot place — is a
            // grant, because the alternative is vouching for it.
            guard decision >= 1, fields.first == "user", fields[decision - 1] == mine
            else { return .grantsAnother }
        }
        return .confersNothing
    }
}

/// The configuration cowork was told to read, acquired through a walk it can
/// vouch for, and the directory that walk ended in — held open for the process
/// lifetime.
///
/// ADR 032 clause 5, and it is the cheapest of the design's decisions: say what
/// a configuration source IS and refuse the rest by name, rather than defending
/// four attacks separately.
///
/// ```
///   A CONFIGURATION SOURCE IS
///     an ABSOLUTE path, walked from a descriptor for `/`
///     no `..`, no empty and no `.` components — refused rather than given
///       backtracking semantics, because backtracking is how a walk leaves the
///       namespace it verified
///     walked COMPONENT BY COMPONENT, and at each step, BEFORE resolving the
///       next name, the current directory established as not mutable by any
///       unprivileged principal in ADR 002's threat model. Ancestors do NOT
///       need effective-UID ownership: a root-owned `/` or `/Users` is fine
///       precisely because no in-scope attacker can rename entries in it
///     a SYMLINK COMPONENT FOLLOWED when neither the link nor the directory
///       holding it is mutable by an in-scope attacker, and refused otherwise;
///       the walk then continues from the target under the same rules
///     ending in a directory the effective UID owns and no other party can
///       mutate, holding a REGULAR FILE with its own integrity predicate, and
///       NOT the same inode as the credential file
///
///   ANYTHING ELSE IS REFUSED BY NAME, BEFORE THE FILE IS PARSED
/// ```
///
/// **Refusing symlink traversal outright was the earlier rule and it was
/// wrong.** Measured on macOS on 2026-08-08, `/var`, `/tmp` and `/etc` are all
/// root-owned symlinks in a root-owned `/`, so that rule refused the platform's
/// own standard layout — over links no unprivileged attacker can retarget.
/// Symlink-ness was never the property that mattered; mutation safety was.
///
/// **Root is out of scope and saying so is the honest part.** "No other party
/// can mutate" is not establishable against a privileged attacker by any
/// combination of ownership, mode and ACL. ADR 002 already excludes the same-UID
/// adversary; clause 7 excludes the privileged one explicitly rather than
/// letting permission bits imply more than they prove.
public struct ConfigurationSource: Sendable {
    /// The name cowork was given, kept as given. Diagnostics quote this rather
    /// than a resolved path: an operator holding several stations needs to
    /// recognise the one they typed.
    public let path: String
    /// The configuration's bytes, read through the descriptor the walk opened —
    /// `CoworkTOML.read(_:)` already takes text, so the parser is untouched and
    /// only the acquisition changes.
    public let text: String
    /// The directory the walk ended in, held for the process lifetime with
    /// `O_CLOEXEC`.
    ///
    /// Never closed, and that is the point rather than an omission (clause 12):
    /// a fresh directory at the same pathname must NOT reach a running cowork,
    /// because re-resolving the pathname is exactly what lets somebody else
    /// choose which directory the name means. `O_CLOEXEC` is equally
    /// load-bearing — without it every worker inherits a handle on the
    /// directory the secret lives in, reachable as `/dev/fd/<n>/.env`, whatever
    /// its environment says.
    let directory: Int32
    /// Where that directory answered to when it was opened. Used to name `.env`
    /// in a diagnostic, never to reach it.
    let directoryPath: String
    /// What the configuration file IS, so a `.env` that turns out to be the same
    /// object can be refused before it is parsed (clause 9). Two hard links give
    /// one inode two non-symlink basenames, so a basename that is not `.env`
    /// establishes nothing.
    let identity: FileIdentity

    /// Whether the file this snapshot was read from still holds these bytes.
    ///
    /// **A cowork server acquires its configuration once and holds it for its
    /// whole life, and that is deliberate rather than an oversight** — the
    /// directory handle above says why, and re-resolving the pathname is exactly
    /// what would let another party choose which file the name means. Nothing
    /// here reloads anything.
    ///
    /// What this adds is the ADMISSION. A dozen servers can be running on one
    /// machine, each holding whatever the file said when it started; an edit
    /// reaches none of them, and every one keeps quoting its snapshot revision
    /// as though it described something current. ADR 001 clause 7 — "nobody
    /// looked" is not nothing — applies just as much to "this is what I read
    /// some hours ago".
    public enum Freshness: Equatable, Sendable {
        /// The bytes on disk are the bytes in this snapshot.
        case unchanged
        /// They are not. This server is still running the old ones.
        case changed
        /// Nobody could look, and that is its own answer rather than either of
        /// the two above. A missing or unreadable file must never be reported as
        /// `unchanged`, which would be cowork claiming a check it did not make.
        case unreadable(because: String)
    }

    /// Look at the file again and say whether it still matches.
    ///
    /// **Through the DIRECTORY HANDLE THIS SOURCE ALREADY HOLDS**, never by
    /// resolving the pathname a second time. The walk that opened that handle is
    /// the whole of what entitles cowork to this file, and re-walking would give
    /// a party who rearranged the directories in between a say in what is read.
    ///
    /// **The BYTES, and never the modification time or the inode.** A `touch`, a
    /// `chmod`, an editor writing the same content back, and a checkout
    /// restoring an identical file all move those and change nothing a reader
    /// cares about. A line that cried stale for them is a line readers learn to
    /// ignore, which converts the real warning into noise — so the comparison is
    /// on content, and an identical rewrite reads `unchanged`.
    public func freshness() -> Freshness {
        let name = (path as NSString).lastPathComponent
        let file = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard file >= 0 else {
            return .unreadable(because: String(cString: strerror(errno)))
        }
        defer { close(file) }
        guard let bytes = Self.wholeFile(file) else {
            return .unreadable(because: String(cString: strerror(errno)))
        }
        guard let now = String(bytes: bytes, encoding: .utf8) else {
            // Not text any more. That is a change, and a definite one — there is
            // no reading of it under which these are still the same bytes.
            return .changed
        }
        // MEASURED, comparing `identity` here instead of the bytes: the
        // journey's `rewrittenIdentically` arm reddens and its other two stay
        // green. A build that watches the filesystem's bookkeeping rather than
        // the content passes two arms out of three, which is exactly why that
        // arm exists.
        return now == text ? .unchanged : .changed
    }

    /// Why a name is not a configuration source. Every one of them is refused
    /// BY NAME, before the file is parsed.
    public enum Refused: Error, Equatable, Sendable, CustomStringConvertible {
        case notAbsolute(String)
        case unusableComponent(String, component: String)
        case configurationCalledDotEnv(String)
        case symlinkedConfiguration(String)
        case notARegularFile(String)
        case notText(String)
        case mutableAncestor(String, because: String)
        case retargetableLink(String)
        case tooManyLinks(String)
        case configurationNotIntegral(String, because: String)
        case unreachable(String, because: String)

        public var description: String {
            switch self {
            case let .notAbsolute(path):
                """
                \(path) is not an absolute path. A relative path has no anchor this design can \
                name, and two implementations would pick different ones
                """
            case let .unusableComponent(path, component):
                """
                \(path) has a `\(component)` component. `..`, `.` and empty components are \
                refused rather than given backtracking semantics — backtracking is how a walk \
                leaves the namespace it verified
                """
            case let .configurationCalledDotEnv(path):
                """
                \(path) is a configuration whose basename is `.env`, which is the name the \
                credential file beside it already has
                """
            case let .symlinkedConfiguration(path):
                """
                \(path) is a symlink. A credential file is defined as the configuration's \
                SIBLING, and a linked configuration leaves two directories with a claim to be \
                that
                """
            case let .notARegularFile(path):
                """
                \(path) is not a regular file. A stream has no sibling directory to hold a \
                credential file, and cowork will not invent a credential root for one
                """
            case let .notText(path):
                "\(path) is not UTF-8 text"
            case let .mutableAncestor(path, because):
                """
                \(path) is reached through \(because). `O_NOFOLLOW` answers "is this a symlink", \
                not "could somebody choose which real directory this name means before I open \
                it" — a rename of two ordinary directories redirects a whole walk with no \
                symlink anywhere
                """
            case let .retargetableLink(path):
                """
                \(path) is a symlink an in-scope attacker could retarget. The link itself is \
                the redirection, so the link gets the mutation predicate too
                """
            case let .tooManyLinks(path):
                "\(path) resolves through more symlinks than cowork will follow"
            case let .configurationNotIntegral(path, because):
                """
                \(path) is \(because). Configuration decides which backends exist and which \
                credentials are referenced before any tool is served, so its BYTES need a \
                predicate and not only a safe name — and recovery from exposure is restoring \
                trusted contents into a fresh inode, never `chmod`
                """
            case let .unreachable(path, because):
                "\(path) could not be reached: \(because)"
            }
        }
    }

    /// Walk it, establish it, and hold the directory it ends in.
    public static func acquire(at path: String) throws(Refused) -> ConfigurationSource {
        guard path.hasPrefix("/") else { throw .notAbsolute(path) }
        var components = path.split(separator: "/", omittingEmptySubsequences: false)
            .dropFirst().map(String.init)
        guard let basename = components.last else { throw .notAbsolute(path) }
        for component in components where component.isEmpty || component == "."
            || component == ".." {
            throw .unusableComponent(path, component: component.isEmpty ? "empty" : component)
        }
        // The cheap obvious case, kept as a name check and no longer claiming
        // to prove separation — clause 9's identity check is what proves it.
        guard basename != CredentialFile.filename else {
            throw .configurationCalledDotEnv(path)
        }

        var held = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard held >= 0 else {
            throw .unreachable(path, because: "/ could not be opened: \(complaint())")
        }
        func giving(up refusal: Refused) -> Refused {
            close(held)
            return refusal
        }
        do { try establish(ancestor: held, at: "/", of: path) }
        catch { throw giving(up: error) }

        var hops = 0
        while components.count > 1 {
            let name = components.removeFirst()
            var entry = stat()
            guard fstatat(held, name, &entry, AT_SYMLINK_NOFOLLOW) == 0 else {
                throw giving(up: .unreachable(path, because: "\(name): \(complaint())"))
            }
            if (entry.st_mode & S_IFMT) == S_IFLNK {
                // The holder was established as beyond reach before this name
                // was resolved, so what is left to ask is whether the LINK
                // itself is one an in-scope attacker could retarget.
                guard entry.st_uid == 0 || entry.st_uid == geteuid() else {
                    throw giving(up: .retargetableLink(path))
                }
                hops += 1
                guard hops <= 64 else { throw giving(up: .tooManyLinks(path)) }
                guard let target = link(at: held, named: name) else {
                    throw giving(up: .unreachable(path, because: "\(name): \(complaint())"))
                }
                let pieces = target.split(separator: "/", omittingEmptySubsequences: false)
                    .map(String.init)
                if target.hasPrefix("/") {
                    // The walk continues from the TARGET under the same rules,
                    // from the root — a safe link into an exposed directory is
                    // still refused, or the rules end at the first link.
                    close(held)
                    held = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
                    guard held >= 0 else {
                        throw .unreachable(path, because: "/ could not be reopened: \(complaint())")
                    }
                    do { try establish(ancestor: held, at: "/", of: path) }
                    catch { throw giving(up: error) }
                    components = Array(pieces.dropFirst()) + components
                } else {
                    components = pieces + components
                }
                for component in components where component.isEmpty || component == "."
                    || component == ".." {
                    throw giving(up: .unusableComponent(
                        path, component: component.isEmpty ? "empty" : component))
                }
                continue
            }
            let next = openat(held, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard next >= 0 else {
                throw giving(up: .unreachable(path, because: "\(name): \(complaint())"))
            }
            close(held)
            held = next
            do { try establish(ancestor: held, at: name, of: path) }
            catch { throw giving(up: error) }
        }

        // The directory `.env` will be opened relative to. Effective-UID
        // ownership here and not merely mutation safety: this is the namespace
        // whose write authority decides which inode the name `.env` denotes.
        var directory = stat()
        guard fstat(held, &directory) == 0 else {
            throw giving(up: .unreachable(path, because: "its directory: \(complaint())"))
        }
        guard directory.st_uid == geteuid() else {
            throw giving(up: .mutableAncestor(
                path, because: "a directory owned by uid \(directory.st_uid) rather than by "
                    + "the account cowork runs as"))
        }
        guard directory.st_mode & S_IRUSR != 0, directory.st_mode & S_IXUSR != 0 else {
            throw giving(up: .mutableAncestor(
                path, because: "a directory cowork cannot read and search"))
        }

        guard let name = components.first else {
            throw giving(up: .notAbsolute(path))
        }
        var entry = stat()
        guard fstatat(held, name, &entry, AT_SYMLINK_NOFOLLOW) == 0 else {
            throw giving(up: .unreachable(path, because: complaint()))
        }
        guard (entry.st_mode & S_IFMT) != S_IFLNK else {
            throw giving(up: .symlinkedConfiguration(path))
        }
        let file = openat(held, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard file >= 0 else {
            throw giving(up: .unreachable(path, because: complaint()))
        }
        defer { close(file) }

        var facts = stat()
        guard fstat(file, &facts) == 0 else {
            throw giving(up: .unreachable(path, because: complaint()))
        }
        guard (facts.st_mode & S_IFMT) == S_IFREG else {
            throw giving(up: .notARegularFile(path))
        }
        guard facts.st_uid == geteuid() else {
            throw giving(up: .configurationNotIntegral(
                path, because: "owned by uid \(facts.st_uid) rather than by the account cowork "
                    + "runs as"))
        }
        guard facts.st_mode & S_IRUSR != 0 else {
            throw giving(up: .configurationNotIntegral(path, because: "not readable by its owner"))
        }
        // Group and other READ stay permitted, deliberately: confidentiality of
        // configuration is a separate policy from integrity of it, and a
        // configuration holds references and never values (ADR 006 clause 1).
        guard facts.st_mode & (S_IWGRP | S_IWOTH) == 0 else {
            throw giving(up: .configurationNotIntegral(
                path, because: "writable by another party at mode "
                    + "0\(String(facts.st_mode & 0o7777, radix: 8))"))
        }
        switch GrantingACL.on(file) {
        case .confersNothing:
            break
        case .grantsAnother:
            throw giving(up: .configurationNotIntegral(
                path, because: "carrying an extended ACL entry granting another party a right"))
        case let .uninspectable(why):
            throw giving(up: .unreachable(
                path, because: "its extended ACL could not be inspected: "
                    + "\(String(cString: strerror(why)))"))
        }

        guard let bytes = wholeFile(file) else {
            throw giving(up: .unreachable(path, because: complaint()))
        }
        guard let text = String(bytes: bytes, encoding: .utf8) else {
            throw giving(up: .notText(path))
        }

        return ConfigurationSource(
            path: path, text: text, directory: held,
            directoryPath: (path as NSString).deletingLastPathComponent,
            identity: FileIdentity(device: UInt64(bitPattern: Int64(facts.st_dev)),
                                   inode: facts.st_ino))
    }

    /// A directory no unprivileged principal in ADR 002's threat model can
    /// rename entries in.
    ///
    /// Ownership by ROOT is acceptable and ownership by the effective UID is
    /// acceptable; ownership by a third unprivileged account is not, because
    /// that account can rename what the next component names. Group or other
    /// READ or SEARCH is permitted throughout — round three, finding 10: a
    /// mode-0755 project directory holding private files is not the threat, and
    /// refusing it would make custom locations unusable for no security gain.
    private static func establish(ancestor descriptor: Int32, at name: String,
                                  of path: String) throws(Refused) {
        var facts = stat()
        guard fstat(descriptor, &facts) == 0 else {
            throw .unreachable(path, because: "\(name): \(complaint())")
        }
        guard (facts.st_mode & S_IFMT) == S_IFDIR else {
            throw .mutableAncestor(path, because: "`\(name)`, which is not a directory")
        }
        guard facts.st_uid == 0 || facts.st_uid == geteuid() else {
            throw .mutableAncestor(
                path, because: "`\(name)`, owned by uid \(facts.st_uid) — an account that can "
                    + "rename its entries")
        }
        guard facts.st_mode & (S_IWGRP | S_IWOTH) == 0 else {
            throw .mutableAncestor(
                path, because: "`\(name)` at mode 0\(String(facts.st_mode & 0o7777, radix: 8)), "
                    + "which another party can create, rename and delete entries in")
        }
        switch GrantingACL.on(descriptor) {
        case .confersNothing:
            return
        case .grantsAnother:
            throw .mutableAncestor(
                path, because: "`\(name)`, which carries an extended ACL entry granting another "
                    + "party a right")
        case let .uninspectable(why):
            throw .unreachable(
                path, because: "`\(name)`: its extended ACL could not be inspected: "
                    + "\(String(cString: strerror(why)))")
        }
    }

    private static func link(at directory: Int32, named name: String) -> String? {
        var buffer = [UInt8](repeating: 0, count: Int(PATH_MAX) + 1)
        let written = buffer.withUnsafeMutableBytes {
            readlinkat(directory, name, $0.baseAddress?.assumingMemoryBound(to: CChar.self),
                       Int(PATH_MAX))
        }
        guard written > 0 else { return nil }
        // `readlink` does not terminate what it writes, so the count is the
        // only thing that says where the target ends.
        return String(decoding: buffer[0..<written], as: UTF8.self)
    }

    /// Every byte of an open descriptor, or nothing.
    static func wholeFile(_ descriptor: Int32) -> [UInt8]? {
        var bytes: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let taken = chunk.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if taken < 0 {
                if errno == EINTR { continue }
                return nil
            }
            guard taken > 0 else { return bytes }
            bytes.append(contentsOf: chunk[0..<taken])
        }
    }

    /// What the last syscall complained about, in words.
    static func complaint() -> String { String(cString: strerror(errno)) }
}
