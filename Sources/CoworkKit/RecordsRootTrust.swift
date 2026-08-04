import Darwin
import Foundation

/// Whether a records root is one this process may serve tools over at all
/// (the 2026-08-04 `list` design, v6).
///
/// One records root is one trust domain: `list` enumerates every task, path
/// and outcome under it, so every process that can open the root — and every
/// MCP client connected to one of those processes — is treated as the same
/// principal. Writing that sentence down does not make it true. Most of it
/// already is: `FileSystemDispatchRecords.init` creates the root `0700` and
/// re-applies `0700` to a root that already existed, so a group- or
/// world-readable root does not survive opening. Two gaps close HERE, before
/// the store ever touches the root:
///
/// - **A root owned by another account.** Refused for the OWNERSHIP, by name,
///   rather than discovered later as whatever `chmod` happens to fail with —
///   an operator acts differently on "cowork cannot write here" and "this
///   root is not yours", which is why the refusal carries its own exit status
///   (`EX_NOPERM`, 77) distinct from the store's `EX_CANTCREAT` (73).
/// - **A root whose FINAL component is a symlink.** A root reached through a
///   substitutable name is a root whose identity can change between the check
///   and every read after it. Only the final component is examined
///   unresolved: intermediate symlinks are fine and must be, because macOS
///   puts every temporary directory under `/var`, which is itself a symlink
///   to `/private/var` — a rule reading "no symlink anywhere in the path"
///   would refuse every root on the machine (design decision 2).
///
/// A path with nothing at it passes: the store creates it `0700`, owned by
/// the running account, which is exactly the state this check demands.
public enum RecordsRootTrust {
    public enum Refused: Error, Equatable, Sendable, CustomStringConvertible {
        case finalComponentIsASymlink(String)
        case ownedByAnotherAccount(String, owner: uid_t, running: uid_t)

        public var description: String {
            switch self {
            case let .finalComponentIsASymlink(path):
                """
                \(path) is a symlink, and a records root reached through a \
                substitutable name is not one cowork may trust
                """
            case let .ownedByAnotherAccount(path, owner, running):
                """
                \(path) is owned by uid \(owner) and cowork is running as uid \
                \(running); a records root cowork does not own is not one it \
                may serve
                """
            }
        }
    }

    /// Refuse a root cowork may not trust; establish nothing else. Called by
    /// the composition root BEFORE the store is constructed, because "before
    /// any tool is served" is the claim — a check performed after the store
    /// has opened the root is a check performed on the other side of the
    /// boundary it guards.
    public static func establish(at path: String) throws {
        var facts = stat()
        // `lstat`, not `stat`: traversal resolves every INTERMEDIATE symlink
        // on the way, and only the final component arrives unresolved — which
        // is exactly the rule.
        guard lstat(path, &facts) == 0 else {
            // Nothing at the path. The store will create it, owned by this
            // account, so there is nothing here to distrust.
            return
        }
        guard (facts.st_mode & S_IFMT) != S_IFLNK else {
            throw Refused.finalComponentIsASymlink(path)
        }
        // The same `lstat` answers the ownership question — the entry is not
        // a link, so these are the directory's own facts.
        guard facts.st_uid == getuid() else {
            throw Refused.ownedByAnotherAccount(path, owner: facts.st_uid,
                                                running: getuid())
        }
    }
}
