import Darwin
import Foundation

/// A role file that is NOT being served, and cowork's own word for why.
///
/// It exists because a role a user is trying to use must be visible when it is
/// broken. A role silently dropped is a tool the caller cannot find, with
/// nothing anywhere saying it was ever meant to be there — the same failure as
/// a dispatch record nobody can read being passed over.
///
/// **`file` is a basename, and `why` is cowork's word.** A role directory may
/// be a project's, which is untrusted input arriving with a cloned repository:
/// neither the file's bytes nor a parser's account of them appears here.
public struct RejectedRole: Equatable, Sendable {
    public let file: String
    public let why: String

    public init(file: String, why: String) {
        self.file = file
        self.why = why
    }

    /// One line for the diagnostic stream, so a user who wrote a bad role
    /// learns at start-up rather than by not finding a tool.
    public var line: String { "role \(file) is not served: \(why)" }
}

/// Every role of one origin, taken ONCE and stable for the life of the server
/// (ADR 013 clause 7).
///
/// Clause 7 is the reason this is a value rather than a reader: `tools/list`
/// and a later invocation must use the same parsed role object. A build that
/// re-read the directory on every call would let a role be edited between
/// discovery and call, so a caller would invoke a tool whose description they
/// read and whose template no longer matched it.
public struct RoleSnapshot: Equatable, Sendable {
    /// Sorted by tool name, so the list a client sees is stable across runs.
    public let roles: [Role]
    /// What was in the directory and is not being served.
    public let rejected: [RejectedRole]

    public init(roles: [Role], rejected: [RejectedRole]) {
        self.roles = roles.sorted { $0.tool < $1.tool }
        self.rejected = rejected
    }

    public static var empty: RoleSnapshot { RoleSnapshot(roles: [], rejected: []) }

    public func role(tool: String) -> Role? { roles.first { $0.tool == tool } }

    /// Both origins as one surface. Global and project roles never collide —
    /// their prefixes differ — so this is a concatenation and never a merge,
    /// and no role can shadow one from another origin (clause 2).
    public func joined(with other: RoleSnapshot) -> RoleSnapshot {
        RoleSnapshot(roles: roles + other.roles, rejected: rejected + other.rejected)
    }
}

/// Reading a directory of `.role` files.
public enum Roles {

    /// The suffix a role file has. Anything else in the directory is somebody
    /// else's file — a README, an editor's backup — and is passed over in
    /// silence rather than reported as a broken role.
    public static let suffix = ".role"

    /// The largest role file cowork will read. The template's ceiling plus room
    /// for the front matter, so a file that could never produce a valid role is
    /// refused before it is read whole rather than after.
    public static var fileCeilingBytes: Int { Role.templateCeilingBytes + 16 * 1024 }

    /// Where a trusted project keeps its roles. NOT configurable, for the
    /// reason `.env` is not: a configurable name widens the trust boundary to
    /// whatever a project asks for, and the point of the trust list is that the
    /// user decided which project, not that the project decided which folder.
    public static let projectDirectory = ".cowork/roles"

    /// The user's own roles, in `roles/` beside the configuration that declares
    /// their backends.
    ///
    /// Beside the configuration for the reason `.env` is: the roles a user has
    /// are the ones next to the file that says what they can dispatch to, and a
    /// second configurable location would be a second trust boundary nobody
    /// reviewed.
    ///
    /// **Resolved by PATHNAME, once, at start-up.** `.env` is reached through
    /// the descriptor the configuration walk pinned, because a directory
    /// swapped in under the same name must not reach a running cowork holding
    /// somebody's key. Roles get no such guarantee, and this says so rather
    /// than implying one: a role directory replaced between start-ups is read
    /// as whatever is there at the next start-up, which is the same exposure as
    /// editing the files in place.
    public static func global(besides source: ConfigurationSource) -> RoleSnapshot {
        read(directory: (source.directoryPath as NSString).appendingPathComponent("roles"),
             origin: .global)
    }

    /// Every valid role in `directory`, and every file that is not one.
    ///
    /// A directory that is not there answers EMPTY and reports nothing: a user
    /// with no roles has no roles, and that is not a fault. A directory that is
    /// there and cannot be listed is reported, because "I could not read it"
    /// and "there is nothing here" are different facts.
    public static func read(directory: String, origin: Role.Origin) -> RoleSnapshot {
        var here = stat()
        guard lstat(directory, &here) == 0 else { return .empty }
        guard (here.st_mode & S_IFMT) == S_IFDIR else {
            return RoleSnapshot(roles: [], rejected: [
                RejectedRole(file: (directory as NSString).lastPathComponent,
                             why: "roles.not-a-directory: cowork looks for `\(suffix)` files in a "
                                 + "directory, and this is not one"),
            ])
        }
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: directory) else {
            return RoleSnapshot(roles: [], rejected: [
                RejectedRole(file: (directory as NSString).lastPathComponent,
                             why: "roles.unreadable-directory: it is there and cowork could not "
                                 + "read it, which is a different fact from there being no roles"),
            ])
        }

        var parsed: [Role] = []
        var rejected: [RejectedRole] = []
        // Sorted, so two runs over the same directory report the same faults in
        // the same order. A directory listing's order is not a fact about it.
        for file in entries.sorted() where file.hasSuffix(suffix) {
            let path = (directory as NSString).appendingPathComponent(file)
            do {
                parsed.append(try Role.parse(try text(at: path, origin: origin),
                                             origin: origin))
            } catch let refused as Role.Refused {
                rejected.append(RejectedRole(file: file, why: refused.description))
            } catch let unreadable as Unreadable {
                rejected.append(RejectedRole(file: file, why: unreadable.why))
            } catch {
                rejected.append(RejectedRole(file: file, why: "role.unreadable"))
            }
        }

        // DUPLICATE NAMES REFUSE BOTH (clause 10). Which file a caller meant is
        // not knowable, and serving whichever the sort happened to reach first
        // would make the answer depend on a filename rather than on a decision.
        var byName: [String: [Role]] = [:]
        for role in parsed { byName[role.name, default: []].append(role) }
        var served: [Role] = []
        for role in parsed {
            guard byName[role.name]?.count ?? 0 > 1 else {
                served.append(role)
                continue
            }
            rejected.append(RejectedRole(
                file: role.name + suffix,
                why: "role.duplicate-name: `\(role.name)` is declared by more than one file in "
                    + "this directory, so which one the tool `\(role.tool)` would carry is "
                    + "decided by a filename. Both are refused"))
        }
        // One report per duplicated NAME rather than one per file: the fault is
        // the name being claimed twice, and it is the same fault whichever file
        // a reader reaches first.
        var seen: Set<String> = []
        rejected = rejected.filter { seen.insert($0.file + $0.why).inserted }

        return RoleSnapshot(roles: served, rejected: rejected)
    }

    /// Where a project's roles are, when a project's roles are trusted at all.
    ///
    /// `nil` is the standing answer, and it is the whole of clause 8: a project
    /// role directory is read only when the user has enabled that project's
    /// CANONICAL path in their own global configuration. A repository that
    /// arrives with `.cowork/roles` full of templates reaches nothing until
    /// somebody who is not the repository says so.
    ///
    /// Canonical on BOTH sides, because a trust list is a decision about a
    /// directory and never about a spelling: `/tmp/x` and `/private/tmp/x` are
    /// the same project on this machine, and a symlink into a trusted path is
    /// not a licence to read the link's target.
    public static func projectRoles(root: String, trusted: [String]) -> String? {
        let canonical = URL(fileURLWithPath: root).resolvingSymlinksInPath().standardized.path
        let enabled = trusted.map {
            URL(fileURLWithPath: $0).resolvingSymlinksInPath().standardized.path
        }
        guard enabled.contains(canonical) else { return nil }
        return (canonical as NSString).appendingPathComponent(projectDirectory)
    }

    // MARK: Reading one file

    private struct Unreadable: Error { let why: String }

    /// One role file's text, under a ceiling and never through a symlink.
    ///
    /// `O_NOFOLLOW` is the enforcement rather than the diagnostic: a role
    /// directory may be a project's, and a link there would let something
    /// outside the project decide which bytes cowork parses into a tool
    /// description the orchestrating model then reads.
    private static func text(at path: String, origin: Role.Origin) throws -> String {
        var link = stat()
        if lstat(path, &link) == 0, (link.st_mode & S_IFMT) == S_IFLNK {
            throw Unreadable(why: "role.symlink: a role directory is not trusted to point "
                + "somewhere else, so a link there is refused rather than followed")
        }
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            throw Unreadable(why: "role.unreachable: \(String(cString: strerror(errno)))")
        }
        defer { close(descriptor) }

        var facts = stat()
        guard fstat(descriptor, &facts) == 0, (facts.st_mode & S_IFMT) == S_IFREG else {
            throw Unreadable(why: "role.not-a-regular-file")
        }
        // ADR 005 clause 6: *"The global configuration AND GLOBAL ROLE FILES
        // must be owned by the current UID and must not be group- or
        // world-writable."* The configuration half was enforced from the start
        // and this half was not — `ConfigurationSource` walks from `/` checking
        // every ancestor, and a role file two directories down was checked for
        // being a symlink, a regular file, small enough and valid UTF-8, and
        // for nothing about who may write it.
        //
        // A global role is the one trusted input that reaches BOTH ends: it
        // becomes a tool description the orchestrating model reads when it
        // decides what to do, AND standing prose ADR 025 delivers to the worker
        // verbatim on every turn. Anything that can rewrite one file can
        // therefore write instructions to both.
        //
        // PROJECT roles are deliberately not held to this. Their directory is
        // untrusted by design and gated instead by ADR 013 clause 8 — the user
        // enables a project by name — and a checkout that happens to be
        // group-writable is a normal thing that gate already accounts for.
        // Being stricter than the clause here would refuse ordinary work.
        if origin == .global {
            guard facts.st_uid == getuid() else {
                throw Unreadable(why: "role.not-owned: a global role file must belong to the "
                    + "account cowork runs as, and this one belongs to uid \(facts.st_uid)")
            }
            guard facts.st_mode & (S_IWGRP | S_IWOTH) == 0 else {
                throw Unreadable(why: "role.writable-by-another: mode "
                    + "0\(String(facts.st_mode & 0o7777, radix: 8)). A global role is both a "
                    + "tool description the orchestrator reads and standing prose the worker "
                    + "is handed verbatim, so anyone who may write it may instruct both")
            }
        }
        guard facts.st_size <= fileCeilingBytes else {
            throw Unreadable(why: "role.file-too-large: \(facts.st_size) bytes, over "
                + "\(fileCeilingBytes). Refused before it is read whole rather than after")
        }
        guard let bytes = ConfigurationSource.wholeFile(descriptor) else {
            throw Unreadable(why: "role.unreachable: \(String(cString: strerror(errno)))")
        }
        guard let text = String(bytes: bytes, encoding: .utf8) else {
            throw Unreadable(why: "role.not-utf8")
        }
        return text
    }
}
