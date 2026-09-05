import Darwin
import Foundation

/// Which directory, if any, cowork puts a worker in before `exec` (ADR 014).
/// Every dispatch makes this choice explicitly: there is no way to omit it, so
/// the choice to apply no directory action can never be an accidental default.
public enum Workspace: Equatable, Sendable {
    /// Cowork applies no directory-changing action. It says nothing about what
    /// the worker may reach — cowork never established that, and reading this
    /// as a grant of authority would credit it with a boundary it never drew.
    case unconfined
    /// Cowork provisions a fresh directory under its own root; the case is
    /// consumed by the Dispatcher before resolution and must never reach a
    /// resolver or a record.
    case provisioned
    case granted(path: String)
}

/// A grant that has been resolved: the directory itself, held open, plus the
/// two weaker facts about it that a record can carry.
///
/// The directory is what the worker is put into, by descriptor. The path is
/// only the name that directory answered to at the moment it was opened, and
/// the identity is what `fstat` on that same descriptor said it was — neither
/// is consulted at the spawn, because a name resolved twice is a name that can
/// point somewhere else the second time.
public struct ResolvedWorkspace: Equatable, Sendable {
    /// The name the directory answered to when it was opened. A weaker fact
    /// than the descriptor beside it, and reported rather than acted on.
    public let path: String
    /// Read from the open descriptor, never from the name. Taken from the name
    /// it would be a claim about whatever answers to that string now, which is
    /// exactly the thing the descriptor exists to stop mattering.
    public let identity: FileIdentity
    /// The directory this grant IS, for as long as whoever resolved it holds
    /// it open. Absent on a grant rebuilt from a record, because a record
    /// stores names and numbers and no run of cowork can reopen another's
    /// descriptor.
    let directory: OpenDirectory?

    /// The path AS THE KERNEL SPELLS IT — `/private/var/…` where `path` says
    /// `/var/…` — which is the only spelling to hand a worker.
    ///
    /// Measured 2026-09-05 with grok: the worker is started INSIDE the
    /// directory through a held descriptor, so its own cwd is the real path,
    /// while `{workspace}` was filled from `path`, the standardized spelling
    /// that drops `/private`. Grok compared the two, took them for different
    /// projects, and ignored the servers file cowork had written into its
    /// directory. Same directory, two names; a harness is entitled to expect
    /// one. Falls back to `path` when the kernel cannot resolve it, which is
    /// the spelling every reader already had.
    public var canonicalPath: String {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        guard realpath(path, &buffer) != nil else { return path }
        return String(cString: buffer)
    }

    public init(path: String, identity: FileIdentity) {
        self.init(path: path, identity: identity, directory: nil)
    }

    init(path: String, identity: FileIdentity, directory: OpenDirectory?) {
        self.path = path
        self.identity = identity
        self.directory = directory
    }

    /// Two grants are the same grant when they name the same directory object.
    /// The open handle is deliberately out of it: it is a resource one process
    /// happens to be holding, not part of what this value says, and comparing
    /// it would make two resolutions of one directory unequal.
    public static func == (lhs: ResolvedWorkspace, rhs: ResolvedWorkspace) -> Bool {
        lhs.path == rhs.path && lhs.identity == rhs.identity
    }
}

/// One open directory, and the only thing allowed to close it.
///
/// It exists because the descriptor cannot be released at resolution: the
/// kernel reads it while `posix_spawn` runs, and a spawn handed a descriptor
/// that has already been closed fails with `EBADF`. So the handle has to
/// survive from the `open` to the return of the spawn, which is a lifetime no
/// value type can express — hence a reference, closed exactly once by whoever
/// resolved it.
///
/// Closing twice would abort the process, and never closing would spend a
/// descriptor per dispatch on a server that is meant to run for weeks. Both are
/// prevented here rather than remembered at each call site.
final class OpenDirectory: @unchecked Sendable {
    /// A lock rather than actor isolation, because this is read from inside a
    /// synchronous spawn on whatever thread performs it, and taking that off to
    /// an actor would put a suspension between authorising a launch and making
    /// it.
    private let lock = NSLock()
    /// Negative once given up, which is what makes a second close harmless and
    /// a use-after-close visible instead of aimed at a stranger's file.
    private var descriptor: Int32

    init(_ descriptor: Int32) {
        self.descriptor = descriptor
    }

    /// Do something with the directory, with it held open for the whole of it.
    ///
    /// The lock is held across the body on purpose: the body is the spawn, and
    /// a close landing in the middle of it is precisely the `EBADF` this type
    /// exists to prevent. `nil` says the handle has already been given up,
    /// which the caller must treat as a grant it cannot deliver rather than as
    /// no grant at all.
    func whileOpen<T>(_ use: (Int32) throws -> T) rethrows -> T? {
        lock.lock()
        defer { lock.unlock() }
        guard descriptor >= 0 else { return nil }
        return try use(descriptor)
    }

    /// Give the directory up. Idempotent, because the alternative to counting
    /// on one caller is closing a descriptor whose number the kernel has since
    /// handed to somebody else.
    func close() {
        lock.lock()
        defer { lock.unlock() }
        guard descriptor >= 0 else { return }
        Darwin.close(descriptor)
        descriptor = -1
    }

    /// The backstop, for a grant resolved outside a dispatch. Nothing in the
    /// product relies on it — the dispatch closes its own — but a resolution
    /// that is never dispatched would otherwise hold a directory for the life
    /// of the process.
    deinit {
        close()
    }
}

/// What a workspace grant BOUGHT, which is not the same fact as where it
/// pointed (ADR 014 clause 10).
///
/// A path alone reads as containment. ADR 014 clause 3 says plainly that it is
/// not — *"V1 does not prevent the same-UID worker from reading or writing
/// elsewhere and does not call this a sandbox"* — so a caller deciding what to
/// trust a worker with was reading a line that promised more than cowork did.
/// The word beside the path is the correction.
///
/// **There is exactly one value, and that is the finding rather than an
/// oversight.** ADR 014 clause 5 gives endpoints a second semantics,
/// `tool_confined`, where cowork-owned file tools may reach beneath the grant
/// and nowhere else. Those tools are ADR 010's closed set, and **ADR 010 is not
/// built** — so this build refuses an endpoint dispatch that names a workspace
/// at all, by name and with its reasons:
///
/// ```
///   a workspace is the directory a WORKER is started in, and omlx/qwen starts
///   none: a model dispatch is one request to a configured host.
/// ```
///
/// A `tool_confined` case here would therefore be a value no dispatch could
/// ever carry, describing a boundary nothing enforces. That is the overclaim
/// this type exists to prevent, so it is absent until the tools are real, and
/// the journey that proved the refusal is the thing standing in its place.
///
/// Derived from the ROUTE, never from the name or the model. A `[cli.*]` row
/// that declares `model_args` runs a local process whatever model it names, so
/// a derivation keyed off "has a model" would get the weaker case backwards.
public enum WorkspaceSemantics: String, Equatable, Sendable {
    /// A local worker, started in the grant. Not a boundary: it is where the
    /// process began and nothing stops it leaving.
    case cwdOnly = "cwd_only"

    /// What this route's grant bought, or nothing at all.
    ///
    /// `nil` wherever a claim would be invented rather than derived: no grant
    /// was made; the record predates routes being written down and cannot say
    /// which transport ran; or the route is an endpoint, which in this build
    /// cannot hold a grant and must not be given a word describing one.
    public static func of(route: DispatchRoute,
                          workspace: ResolvedWorkspace?) -> WorkspaceSemantics? {
        guard workspace != nil else { return nil }
        switch route {
        case .exactCLI, .modelCLI: return .cwdOnly
        case .provider, .unrecorded: return nil
        }
    }
}

/// What makes a directory *that* directory, rather than whatever now answers
/// to its name.
public struct FileIdentity: Equatable, Sendable {
    public let device: UInt64
    public let inode: UInt64

    public init(device: UInt64, inode: UInt64) {
        self.device = device
        self.inode = inode
    }
}
