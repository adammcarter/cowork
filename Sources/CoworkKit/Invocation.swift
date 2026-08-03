import Foundation

/// Exactly how a worker is launched: the argument array, whatever goes on its
/// stdin, and the environment entries this backend adds. Nothing here is ever
/// parsed as command text — arguments are an array and stay one (ADR 007
/// clause 3).
public struct Invocation: Equatable, Sendable {
    /// The explicit path to run. It travels with the arguments because an
    /// invocation missing it is not one — nobody downstream can launch it, and
    /// nothing would notice it had gone.
    public let executable: String
    public let arguments: [String]
    /// Written to the child's stdin, then closed. `nil` means nothing is
    /// written, which is the case for a backend taking its task as an argument.
    public let stdin: Data?
    public let environment: [String: String]

    public init(executable: String, arguments: [String], stdin: Data? = nil,
                environment: [String: String] = [:]) {
        self.executable = executable
        self.arguments = arguments
        self.stdin = stdin
        self.environment = environment
    }

    /// The argument that means "the task goes here". Substitution is
    /// whole-element: an argument that *is* this token is replaced, and one
    /// that merely contains it is left verbatim. That is what makes a task
    /// value unable to add an argument or become a command — the array
    /// structure is fixed before any task is seen.
    static let taskToken = "{task}"

    /// Build the invocation this descriptor makes of this task.
    public static func building(_ task: String, with descriptor: Descriptor) -> Invocation {
        switch descriptor.taskDelivery {
        case .argv:
            Invocation(
                executable: descriptor.executable,
                arguments: descriptor.arguments.map { $0 == taskToken ? task : $0 },
                environment: descriptor.environment)
        case .stdinRaw:
            // The arguments are left exactly as declared: the task has already
            // been delivered, and substituting it here too would send it twice.
            Invocation(
                executable: descriptor.executable,
                arguments: descriptor.arguments,
                stdin: Data(task.utf8),
                environment: descriptor.environment)
        }
    }

    /// This invocation laid over a base environment. The backend's own entries
    /// win, which is how a row puts its own bin directory at the head of PATH.
    public func overriding(_ base: [String: String]) -> Invocation {
        Invocation(executable: executable, arguments: arguments, stdin: stdin,
                   environment: base.merging(environment) { _, backend in backend })
    }
}
