import Foundation

/// What a caller declared about tearing its provisioned directory down, frozen
/// into the record at birth (ADR 027 clauses 3 and 4).
///
/// The argv is the CALLER'S command, run as data under ADR 007's rules — never
/// through a shell, never authored or edited by cowork. The endings are the
/// terminal states teardown runs on: `succeeded` by default, widen-only, and
/// recorded here rather than read from configuration so a policy is the one
/// the dispatch was born with, whatever the file says by the time it settles.
public struct TeardownDeclaration: Equatable, Sendable {
    /// The command, whole. The first element is an absolute path; an element
    /// that IS `{workspace}` is substituted whole-element on the invocation
    /// grammar's own rule, and one that merely contains it was refused at
    /// declaration.
    public let argv: [String]
    /// The endings teardown runs on. Always contains `.succeeded` — a
    /// declaration that omits it was refused, so nothing downstream re-checks.
    public let endings: Set<DispatchState>

    /// ADR 027 clause 4: the default runs teardown on `succeeded` only. Every
    /// other ending is a state a person may need to inspect.
    public static let defaultEndings: Set<DispatchState> = [.succeeded]

    /// The store version whose records carry the teardown family of fields —
    /// the birth-frozen declaration, `provisioned`, `everSpawned` and the
    /// two-stage fact. Bumped in the same commit that added the fields, on the
    /// rule `versionThatCarriesAModelRoute` states: a field added without
    /// moving the version leaves nothing able to tell an old record from a
    /// broken new one. Absence below this version is HISTORY and decodes to
    /// the truthful defaults — undeclared, never provably spawned, no fact.
    public static let versionThatCarriesATeardown = 6

    public init(argv: [String], endings: Set<DispatchState> = Self.defaultEndings) {
        self.argv = argv
        self.endings = endings
    }
}

/// What a caller ASKED for at dispatch, before the declaration gate has judged
/// it. One value rather than two sibling arguments, on the workspace-union
/// precedent: the endings live beside their command, so an endings list with
/// nothing to govern is unrepresentable rather than refused.
///
/// `on` carries the caller's raw words — the gate refuses unknown, duplicate
/// and non-terminal names by name, and a typed set here would have swallowed
/// exactly the strings those refusals must carry.
public struct TeardownRequest: Equatable, Sendable {
    public let command: [String]
    public let on: [String]?

    public init(command: [String], on: [String]? = nil) {
        self.command = command
        self.on = on
    }
}

/// What HAPPENED about teardown, in two stages, written after the fact and
/// never predicted (ADR 027 clause 8).
///
/// Stage one is the caller's command: how it exited, whether the deadline
/// killed it, and a bounded slice of what it said. Stage two is cowork's own
/// reclaim, in NEUTRAL wording — a hook like `git worktree remove` may
/// legitimately take the directory with it, and the reclaim finding nothing
/// left to remove is that story ending well, not a failure.
public struct TeardownFact: Equatable, Sendable, Codable {
    public struct Hook: Equatable, Sendable, Codable {
        /// The exit status, or `nil` when the deadline killed the command
        /// before it produced one.
        public let exit: Int32?
        /// Whether the fixed deadline expired and the command was stopped.
        public let deadlineExpired: Bool
        /// A bounded slice of what the command said — diagnostics for a
        /// person, never a transcript.
        public let diagnostics: String

        public init(exit: Int32?, deadlineExpired: Bool = false, diagnostics: String = "") {
            self.exit = exit
            self.deadlineExpired = deadlineExpired
            self.diagnostics = diagnostics
        }
    }

    /// What the reclaim came to. `already_absent` is the neutral word for a
    /// directory the hook had already removed; the refusals carry the reclaim
    /// protocol's own vocabulary.
    public enum Reclaim: String, Equatable, Sendable, Codable {
        case removed
        case alreadyAbsent = "already_absent"
        case refusedBoundary = "refused_boundary"
        case refusedNotCondemned = "refused_not_condemned"
        case mismatchRepaired = "mismatch_repaired"
        case mismatchUnrepaired = "mismatch_unrepaired"
    }

    /// Stage one. `nil` when the run never reached the hook.
    public let hook: Hook?
    /// Stage two. `nil` when the run never reached the reclaim.
    public let reclaim: Reclaim?

    public init(hook: Hook?, reclaim: Reclaim?) {
        self.hook = hook
        self.reclaim = reclaim
    }
}

/// Runs a settled dispatch's declared teardown: the caller's command first,
/// cowork's reclaim after it, and a fact recorded either way.
///
/// It holds the process seam and the workspace root and NO policy: whether a
/// dispatch is torn down at all was decided by the gates before anything
/// reaches here. Optional on the registry — `nil` is teardown off, so a
/// registry constructed without one acquires no filesystem authority.
///
/// SKELETON — deliberately inert. The red tests assert the behaviour this
/// type's builder owes; a skeleton that did any of it would turn a red test
/// green for a reason nobody built.
public final class TeardownRunner: @unchecked Sendable {
    /// The fixed deadline the caller's command runs under. A hook is cleanup,
    /// not a second worker; one that outlives this is killed and the kill is
    /// recorded.
    public static let hookDeadline: Duration = .seconds(60)
    /// The most of the hook's output that is kept as diagnostics.
    public static let hookOutputBytes = 4096

    private let control: any ProcessControl
    private let root: WorkspaceRoot
    private let deadline: Duration

    /// `deadline` is injectable for tests and defaulted to the named constant
    /// for every production caller — the composition root passes nothing.
    public init(control: any ProcessControl, root: WorkspaceRoot,
                deadline: Duration = TeardownRunner.hookDeadline) {
        self.control = control
        self.root = root
        self.deadline = deadline
    }

    /// Run this settled record's declared teardown: hook, then reclaim.
    ///
    /// The hook is spawned through the process seam — its own group, CLOEXEC,
    /// clean signals — from cowork's own directory, never the doomed one, under
    /// a `ChildEnvironment` base carrying no credential keys. A non-zero or
    /// overrunning hook is recorded and NEVER stops the reclaim.
    public func tearDown(_ record: DispatchRecord) async -> TeardownFact {
        // SKELETON: nothing runs, nothing is removed, nothing is recorded.
        TeardownFact(hook: nil, reclaim: nil)
    }

    /// The records-driven startup pass (risk R3): roll back every ROOT-LEVEL
    /// directory whose dispatch record proves the worker was never spawned.
    ///
    /// A crash between provisioning and the spawn strands the directory at the
    /// root, and the shipped sweep never touches the root — it completes only
    /// work durable condemnation records authorize. This pass closes that leak
    /// through the existing public `rollback()`, and only where the record
    /// proves it: the directory must exist, the record must say provisioned
    /// and never spawned, and a directory with no record is nobody's to guess
    /// about.
    public func sweepNeverSpawned(records: FileSystemDispatchRecords) -> [Reclamation] {
        // SKELETON: the leak stays open until the builder closes it.
        []
    }
}
