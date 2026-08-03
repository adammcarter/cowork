/// How one backend is invoked, in the config file's own vocabulary (ADR 007
/// clause 2). The key names are the ones `examples/config.toml` already uses,
/// so widening the format later adds fields rather than reshaping what is
/// built on top of this.
///
/// This is the subset the dispatch journey needs. `workspace_args`,
/// `standing_file`, `isolate`, `output` and `verdict` are real keys in the
/// file and are deliberately absent here.
public struct Descriptor: Equatable, Sendable {

    /// Where the prompt is carried to the process. Named for the file's
    /// `task_delivery` values.
    public enum TaskDelivery: String, Equatable, Sendable {
        /// The task replaces the `{task}` argument.
        case argv
        /// The task is written to the child's stdin as raw bytes.
        case stdinRaw = "stdin_raw"
    }

    public let executable: String
    public let arguments: [String]
    public let taskDelivery: TaskDelivery
    public let environment: [String: String]

    public init(
        executable: String,
        arguments: [String],
        taskDelivery: TaskDelivery,
        environment: [String: String] = [:]
    ) {
        self.executable = executable
        self.arguments = arguments
        self.taskDelivery = taskDelivery
        self.environment = environment
    }
}
