import Darwin
import Foundation

/// Where a detached worker's four files live, under the records store.
///
/// **Files and not pipes, and that is the whole of what keeps the worker
/// alive.** Measured 2026-09-03 against the real syscalls: a worker holding
/// pipes the parent owns dies at its next write once the parent has gone —
/// `SIGPIPE`, delivered because the spawn resets signal dispositions — while the
/// same worker writing into files survives with its own group and no session
/// change at all. So the sink is the load-bearing separation, and `setsid` buys
/// a different property stated where it is set.
///
/// They live under the RECORDS ROOT and never in a caller-supplied workspace,
/// on exactly the argument `OutputGeneration.directory(of:under:)` makes: a
/// dispatch with `workspace: null` has no project to live in, the workspace is
/// caller-supplied, and a `.cowork/` inside a repository gets committed.
public struct DetachedSinks: Equatable, Sendable {
    /// The file the worker reads its task from, or `nil` for a row that
    /// delivers no task on stdin — in which case stdin is `/dev/null`.
    ///
    /// A FILE and never an inherited descriptor. A worker that slurps its own
    /// stdin has to reach end-of-file, and the parent that would have closed a
    /// pipe for it may already be gone.
    public let input: URL?
    public let output: URL
    public let errors: URL
    /// Where the wrapper writes how the worker ended. See `DetachedEnding`.
    public let exit: URL

    public init(input: URL? = nil, output: URL, errors: URL, exit: URL) {
        self.input = input
        self.output = output
        self.errors = errors
        self.exit = exit
    }

    /// The directory a dispatch's detached files live in.
    public static func directory(of id: DispatchID, under root: URL) -> URL {
        root.appendingPathComponent(id.value).appendingPathComponent("detached")
    }

    /// The four files of one dispatch, in that directory.
    ///
    /// One spelling, used by the spawn, by the seal and by the adopter alike. A
    /// writer naming one path while a reader looked for a slightly different one
    /// would be a transcript nobody can find.
    public static func of(_ id: DispatchID, under root: URL, task: Bool) -> DetachedSinks {
        let home = directory(of: id, under: root)
        return DetachedSinks(input: task ? home.appendingPathComponent("task") : nil,
                             output: home.appendingPathComponent("stdout"),
                             errors: home.appendingPathComponent("stderr"),
                             exit: home.appendingPathComponent("exit"))
    }
}

/// The worker a record is answerable for, written down so a LATER process can
/// find it.
///
/// **The pid and its start time, always together.** The pid alone is worthless
/// by the time anybody reads this back: the kernel reuses the number, and a
/// later cowork acting on it — waiting on it, signalling it, calling it this
/// dispatch's — would be acting on whatever process was given it next. That is
/// the same argument `SpawnLedgerEntry` makes at spawn time, and this is the
/// durable half of it.
///
/// The group travels too, because they promise different things: the pid is
/// what is identified, and the group is what a cancel signals. They are equal
/// for a detached worker — a session leader leads its own group — and keeping
/// them apart is what stops code reaching for the wrong one and still compiling.
public struct RecordedWorker: Equatable, Sendable {
    public let pid: pid_t
    public let started: ProcessStartTime
    public let group: pid_t

    public init(pid: pid_t, started: ProcessStartTime, group: pid_t) {
        self.pid = pid
        self.started = started
        self.group = group
    }

    /// Whether the process wearing this number NOW is the one that was recorded.
    ///
    /// The whole reused-pid guard, in one line and one place. Equality of the
    /// raw kernel pair and nothing looser: a start time that differs by a
    /// microsecond is a different process, because that is the only thing the
    /// kernel guarantees tells two users of one number apart.
    public func isStill(_ identity: ProcessIdentity) -> Bool {
        identity.started == started
    }

    /// Whether this run's ceiling has passed at the given wall-clock second.
    ///
    /// `nil` is never past. A row that declared no `timeout_seconds` gave its
    /// worker no ceiling at all, and a later cowork stopping it for time would
    /// be enforcing a bound nobody wrote down.
    public func isPast(deadline: Int?, at now: Int) -> Bool {
        guard let deadline else { return false }
        return now > deadline
    }
}

/// How a detached worker ended, as the only party that could still see it wrote
/// it down.
///
/// **Nobody waits on a process that is not their child.** A detached worker
/// outlives the cowork that spawned it, and `wait(2)` destroys the status with
/// the process — so by the time a later cowork adopts the record there is no
/// number left in the kernel to ask for. The status has to have been written
/// somewhere while the worker was still ending, and the only thing present at
/// that moment is the worker's own process tree.
///
/// So cowork wraps the row's command in `/bin/sh` and the shell writes the
/// status down. The wrapper is PRODUCT-AGNOSTIC — it knows nothing about which
/// agent is running, substitutes nothing into the command, and passes the row's
/// executable and every argument through as `"$@"`.
///
/// **What an `exit_code` row gets when the code is unknowable**: nothing
/// invented. A worker cowork itself SIGKILLed takes its wrapper with it, so the
/// file is never written, and `read(from:)` answers `nil` — which reaches the
/// verdict as `ExitStatus.unreported`, the case that already exists for exactly
/// this and whose `code` is `-1` so it can never be mistaken for a success. A
/// `declared_result` row is unaffected: its answer is in the declaration
/// channel, which the worker wrote before it went.
public enum DetachedEnding: Equatable, Sendable {
    case exited(code: Int32)
    case killed(by: Int32)

    /// What the wrapper writes: the shell's own `$?`, and nothing else.
    ///
    /// A shell reports a signalled child as `128 + signal`, which is the one
    /// ambiguity in this encoding and it is the shell's rather than cowork's: a
    /// program that genuinely exits 137 is indistinguishable from one killed by
    /// `SIGKILL`. It is accepted rather than worked around because the
    /// alternatives are worse — a wrapper that inspected `wait` status itself
    /// would be a program cowork ships and has to trust on every machine.
    static let signalled: Int32 = 128

    public var status: ExitStatus {
        switch self {
        case let .exited(code): .exited(code: code)
        case let .killed(signal): .killed(by: signal)
        }
    }

    /// What the wrapper wrote, or `nil` when nobody wrote anything readable.
    ///
    /// `nil` for three different situations that are one fact to a caller — the
    /// worker is still running, the wrapper was killed before it could write, or
    /// the file says something this build cannot read. None of them may come
    /// back as an ending, and above all none may come back as a success: absent
    /// evidence is never filled in (ADR 001 clause 7).
    public static func read(from file: URL) -> DetachedEnding? {
        guard let text = try? String(contentsOf: file, encoding: .utf8),
              let raw = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              raw >= 0 else { return nil }
        return raw > signalled && raw < signalled + NSIG
            ? .killed(by: raw - signalled)
            : .exited(code: raw)
    }

    /// The shell program the wrapper runs, with the exit file as `$0` and the
    /// row's own command as `"$@"`.
    ///
    /// Written by rename, so a reader never sees half a number: the partial is
    /// in the same directory, so the rename is on one filesystem and atomic.
    static let program = #"""
        "$@"; s=$?; printf %s "$s" > "$0.partial" && mv -f "$0.partial" "$0"
        """#

    /// Where the shell is. Absolute, because a detached spawn puts the child
    /// into the caller's workspace exactly as an attached one does, and a
    /// relative image would let that workspace choose which shell runs.
    static let shell = "/bin/sh"
}
