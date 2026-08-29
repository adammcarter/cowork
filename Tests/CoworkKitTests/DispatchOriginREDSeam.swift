@testable import CoworkKit
import Darwin
import Foundation
import Testing

/// Compile-valid RED for an API that does not exist yet.
///
/// The production seam this test set assumes is an overload of `Dispatcher.init`
/// which receives four raw observations: cowork's pid, a per-pid process-table
/// read, the environment, and the current working directory. The per-pid read
/// returns the kernel start-time pair already represented by `ProcessStartTime`,
/// the parent pid, the command name when readable, and the controlling tty name
/// when present. `Dispatcher` — not the seam — owns the ancestor walk, pid-1 and cycle
/// termination, `TMUX_PANE` policy, and construction of `DispatchRecord.origin`.
/// This seam pins that policy without consulting the test runner's machine. Wiring
/// a real observer through the ordinary production initializer and `main.swift` is
/// intentionally a later real-binary journey, not a machine-dependent unit test.
///
/// These protocol-extension members are fallbacks only. Swift gives an inherent
/// production member precedence over them, so adding the real initializer and
/// `origin` properties makes the behavioural tests exercise production without
/// editing this RED set. Until then, dispatch uses the old initializer and every
/// attempted origin read records the one expected missing-feature issue.
protocol DispatchOriginObservableAtRED {}
extension Dispatcher: DispatchOriginObservableAtRED {}

typealias RawDispatchOriginProcess = (
    startedAt: ProcessStartTime,
    parentProcessID: pid_t,
    command: String?,
    terminal: String?
)

extension DispatchOriginObservableAtRED where Self == Dispatcher {
    init(
        configuration: Configuration,
        registry: Registry,
        control: any ProcessControl,
        events: @escaping @Sendable () -> any ProcessEventSource,
        workspaces: Workspaces,
        originProcessID: pid_t,
        readOriginProcess: @escaping @Sendable (pid_t) -> RawDispatchOriginProcess?,
        originEnvironment: [String: String],
        originWorkingDirectory: String
    ) {
        // Keep every observation referenced so a typo in the assumed seam is a
        // compile error rather than an argument silently discarded by the tests.
        _ = originProcessID
        _ = readOriginProcess
        _ = originEnvironment
        _ = originWorkingDirectory
        self = Dispatcher(configuration: configuration, registry: registry,
                          control: control, events: events, workspaces: workspaces)
    }
}

/// The agent-session shape the capture tests need while production has not yet
/// made it part of `DispatchOrigin`. The inherent production property wins
/// member lookup once GREEN lands, leaving this fallback only to make absence
/// a visible RED failure instead of a test-compilation accident.
struct AgentSessionIdentityAtRED: Equatable {
    let providerID: String
    let nativeSessionID: String
}

protocol DispatchOriginAgentSessionObservableAtRED {}
extension DispatchOrigin: DispatchOriginAgentSessionObservableAtRED {}

extension DispatchOriginAgentSessionObservableAtRED where Self == DispatchOrigin {
    var agentSession: AgentSessionIdentityAtRED? {
        Issue.record("DispatchOrigin.agentSession is not implemented")
        return nil
    }
}

/// The shape the tests need while the real `DispatchOrigin` type is absent.
/// No test constructs one: origin remains mechanically observed, never caller
/// supplied. The fields only let the same test source compile on both sides of
/// RED; inherent production properties win member lookup at GREEN.
struct MissingDispatchOriginAtRED: Equatable, Sendable {
    let processID: pid_t
    let startedAt: ProcessStartTime
    let launcherProcessID: pid_t?
    let launcherCommand: String?
    let terminal: String?
    let tmuxPane: String?
    let workingDirectory: String
}

protocol DispatchOriginReadableAtRED {}
extension DispatchRecord: DispatchOriginReadableAtRED {}
extension DispatchStatus: DispatchOriginReadableAtRED {}
extension DispatchRow.Facts: DispatchOriginReadableAtRED {}

extension DispatchOriginReadableAtRED {
    var origin: MissingDispatchOriginAtRED? {
        Issue.record("Dispatch origin is not built: this outward value has no `origin` fact")
        return nil
    }
}

protocol DispatchOriginVersionReadableAtRED {}
extension DispatchRecord: DispatchOriginVersionReadableAtRED {}

extension DispatchOriginVersionReadableAtRED where Self == DispatchRecord {
    static var versionThatCarriesOrigin: Int {
        Issue.record("Dispatch origin is not built: the durable origin version is absent")
        return DispatchRecord.versionThatCarriesTags + 1
    }
}

/// A deterministic process table. There is no dependency on the test runner's
/// ancestry, terminal, environment, clock, or pid reuse.
final class DispatchOriginProcessTable: @unchecked Sendable {
    struct Row: Sendable {
        let startedAt: ProcessStartTime
        let parentProcessID: pid_t
        let command: String?
        let terminal: String?

        init(
            seconds: Int64,
            microseconds: Int64,
            parentProcessID: pid_t,
            command: String?,
            terminal: String?
        ) {
            startedAt = ProcessStartTime(seconds: seconds, microseconds: microseconds)
            self.parentProcessID = parentProcessID
            self.command = command
            self.terminal = terminal
        }

        var raw: RawDispatchOriginProcess {
            (startedAt, parentProcessID, command, terminal)
        }
    }

    private let lock = NSLock()
    private var rows: [pid_t: Row]
    private var reads: [pid_t] = []
    private let vanishOnSecondRead: Bool

    init(_ rows: [pid_t: Row], vanishOnSecondRead: Bool = false) {
        self.rows = rows
        self.vanishOnSecondRead = vanishOnSecondRead
    }

    func read(_ pid: pid_t) -> RawDispatchOriginProcess? {
        lock.withLock {
            if vanishOnSecondRead, reads.contains(pid) {
                reads.append(pid)
                return nil
            }
            reads.append(pid)
            return rows[pid]?.raw
        }
    }

    var readProcessIDs: [pid_t] { lock.withLock { reads } }
}
