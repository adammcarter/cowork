// swiftlint:disable multiline_arguments
// A declarative table, not code: each key's facts sit together on a line so the
// schema reads as a map. One-per-line here would triple its length and hide the
// shape that makes it reviewable.
/// Version 1: the keys the tree this package replaces actually accepted, and
/// nothing it accepted but never built.
public struct SchemaV1: SchemaDescribing {
  public let version = 1

  public let topLevelKeys: [any KeyDescribing] = [
    Key(
      "schema", .integer, .required,
      meaning: "The schema version this file is written to. The first line of the file.",
    ),
  ]

  public let tables: [any TableDescribing] = [
    Self.general, Self.provider, Self.cli, Self.mcp, Self.profile, Self.retention, Self.roles,
  ]

  public init() {}

  private static let general = Table("general", keys: [
    Key(
      "workers.attachment", .oneOf(Attachment.allCases.map(\.rawValue)),
      .optional(default: "detached"),
      meaning: "Whether a worker dies with the session that started it, or survives to be "
        + "adopted by the next cowork.",
    ),
    Key(
      "sessions.label_from", .stringList,
      meaning: "Environment variables a session's label is read from, first stated wins. "
        + "COWORK_SESSION still comes first; absent, a session is filed under its process.",
    ),
  ])

  private static let provider = Table("provider", kind: .keyed, keys: [
    Key(
      "kind", .oneOf(ProviderKind.allCases.map(\.rawValue)), .required,
      meaning: "Which wire shape the endpoint speaks.",
    ),
    Key("base_url", .url, .required, meaning: "The origin, with no trailing path."),
    Key(
      "chat_path", .string,
      meaning: "Path of the chat endpoint, when it is not the kind's standard one.",
    ),
    Key(
      "models_path", .string,
      meaning: "Path that lists models, when it is not the kind's standard one.",
    ),
    Key(
      "credential", .credentialReference,
      meaning: "Sent as the kind's authorisation header. Absent means the endpoint takes none.",
    ),
  ])

  private static let cli = Table(
    "cli", kind: .keyed,
    keys: [
      // Starting it.
      Key("executable", .path, .required, meaning: "The program. Never substituted."),
      Key("args", .stringList, .required, meaning: "Every launch. Tokens are filled."),
      Key(
        "model_args", .stringList,
        meaning: "Appended when the dispatch names a model. Must carry {model}.",
      ),
      Key(
        "allowed_models", .stringList,
        meaning: "Optional nonempty list of distinct model IDs this row may run. Requires "
          + "model_args and an explicit model on every dispatch or resume. Profiles may narrow it.",
      ),
      Key(
        "effort_args", .stringList,
        meaning: "Appended when the dispatch names an effort. Must carry {effort}.",
      ),
      Key(
        "workspace_args", .stringList,
        meaning: "Appended when a workspace is granted; must carry {workspace}. Absent, the "
          + "worker is started in the workspace instead.",
      ),
      Key(
        "resume_args", .stringList,
        meaning: "Replaces args on a follow-up. Must carry {resume}. Requires continuation_field.",
      ),
      Key(
        "credential", .credentialReference,
        meaning: "Placed in the worker's environment under the variable the reference names.",
      ),
      Key(
        "credential_destination",
        .string,
        meaning: "Destination variable, independent of credential source.",
      ),
      Key(
        "providers", .identifiers(in: "provider"),
        meaning: "Endpoints this row fronts: a dispatch <id>/<provider>/<model> hands the worker "
          + "that provider's credential and nothing else.",
      ),
      Key(
        "timeout_seconds", .integer,
        meaning: "The only clock. Absent, the worker runs until it ends or is cancelled.",
      ),
      Key(
        "workers", .oneOf(Attachment.allCases.map(\.rawValue)),
        meaning: "Overrides [general] workers.attachment for this row.",
      ),
      Key(
        "approval", .oneOf(ApprovalPosture.allCases.map(\.rawValue)), .required,
        meaning: "The approval posture this row's args implement. A bypass row is refused "
          + "unless the dispatch itself asks to bypass.",
      ),
      // The task and the standing text.
      Key(
        "task_delivery", .oneOf(TaskDelivery.allCases.map(\.rawValue)), .required,
        meaning: "Where the task goes. argv requires {task} to be a whole element of args.",
      ),
      Key(
        "standing_file", .path,
        meaning: "The carrier's NAME, written {workspace}/name; no dot segments. "
          + "Cowork writes it under its own records, never in the workspace.",
      ),
      Key(
        "standing_args", .stringList,
        meaning: "Appended when a standing file was written. Must carry {standing_file}.",
      ),
      // Reading the answer and judging it.
      Key(
        "output", .oneOf(OutputMode.allCases.map(\.rawValue)), .required,
        meaning: "How the answer is found in stdout.",
      ),
      Key(
        "verdict", .oneOf(VerdictRule.allCases.map(\.rawValue)), .required,
        meaning: "How success is judged. declared_result and stop_reason need an output that "
          + "carries the field.",
      ),
      Key(
        "continuation_field", .string,
        meaning: "The field in the answer that identifies the session, kept for resume_args.",
      ),
      // Tool servers: by flag or by file, never both.
      Key(
        "mcp_args", .stringList,
        meaning: "Appended once when servers are named. Must carry {mcp_config}, the file cowork "
          + "writes.",
      ),
      Key(
        "mcp_server_args", .stringList,
        meaning: "Appended once per named server. May carry {mcp_name}, {mcp_command}, "
          + "{mcp_arguments}.",
      ),
      Key(
        "mcp_env_args", .stringList,
        meaning: "Appended once per environment entry of each named server. May carry "
          + "{mcp_name}, {mcp_env_key}, {mcp_env_value}.",
      ),
      Key(
        "mcp_file", .relativePath,
        meaning: "The file cowork writes into a provisioned workspace for a program that reads "
          + "its servers from disk. Refused with mcp_args.",
      ),
      Key(
        "mcp_file_format", .oneOf(ToolServerFileFormat.allCases.map(\.rawValue)),
        meaning: "Required with mcp_file.",
      ),
      Key(
        "mcp_variable", .string,
        meaning: "The environment variable a program reads its servers from, as one JSON "
          + "document cowork renders. Nothing is written to disk or added to argv. Refused "
          + "beside mcp_file, mcp_args, mcp_server_args and mcp_env_args.",
      ),
      Key(
        "mcp_variable_format", .oneOf(ToolServerVariableFormat.allCases.map(\.rawValue)),
        meaning: "Required with mcp_variable: where in the document the servers go.",
      ),
      Key(
        "mcp_variable_base", .string,
        meaning: "A JSON object the servers are put beside, for the rest of the program's "
          + "configuration. It may not set the format's own servers key.",
      ),
      Key(
        "mcp_protocol", .string,
        meaning: "The MCP revision this program's client opens a server with, as measured. "
          + "Cowork hands its own worker server (ask_parent, tell_parent, finish) only to a "
          + "row declaring \(ToolServerRevision.served), the one revision it speaks.",
      ),
      // The worker's environment.
      Key(
        "env", .table(of: .string),
        meaning: "Placed in the worker's environment. Tokens are filled. Protected variables "
          + "and secret-shaped values are refused by name.",
      ),
    ],
    subtables: [
      Table("models", keys: [
        Key(
          "source", .oneOf(ModelListSource.allCases.map(\.rawValue)), .required,
          meaning: "Run the executable and read lines, or speak JSON-RPC to it over stdio.",
        ),
        Key("args", .stringList, .required, meaning: "The arguments for that run."),
      ]),
      Table("isolate", keys: [
        Key(
          "var", .string, .required,
          meaning: "The environment variable that names the throwaway home, e.g. CODEX_HOME.",
        ),
        Key(
          "seed", .path, .required,
          meaning: "One file copied into the fresh home before launch, e.g. the auth file.",
        ),
        Key(
          "also", .stringList,
          meaning: "More environment variables, each naming an empty directory of its own "
            + "inside the home, e.g. XDG_DATA_HOME.",
        ),
      ]),
      Table("session", keys: [
        Key(
          "protocol", .oneOf(SessionProtocol.allCases.map(\.rawValue)),
          meaning: "How turns are exchanged with a long-lived worker.",
        ),
        Key("args", .stringList, meaning: "Launch arguments for the session form."),
        Key("resume_args", .stringList, meaning: "Re-attach arguments. Must carry {resume}."),
        Key("driver", .string, meaning: "The turn strategy, e.g. resume-per-turn."),
        Key("turn_seconds", .integer, meaning: "Bound on one turn. No default."),
        Key(
          "input_wait_seconds", .integer,
          meaning: "Bound on waiting for input to be accepted. No default.",
        ),
        Key("total_seconds", .integer, meaning: "Bound on the whole session. No default."),
      ]),
    ],
  )

  private static let mcp = Table(
    "mcp", kind: .keyed,
    keys: [
      Key(
        "command", .path, .required,
        meaning: "The server program. Never substituted, never overridable from a dispatch.",
      ),
      Key("args", .stringList, meaning: "Tokens are filled. Never overridable from a dispatch."),
      Key(
        "env", .table(of: .string),
        meaning: "The server's environment. Tokens are filled. A dispatch may override any "
          + "entry except protected or secret-shaped ones.",
      ),
    ],
  )

  private static let profile = Table("profile", kind: .keyed, keys: [
    Key("cli", .identifiers(in: "cli"), meaning: "The rows this profile may dispatch."),
    Key(
      "providers", .identifiers(in: "provider"),
      meaning: "The endpoints this profile may dispatch.",
    ),
    Key("models", .stringList, meaning: "The models this profile may name."),
    Key("cli_models", .table(of: .stringList), meaning: "Per-row model lists."),
  ])

  private static let retention = Table("retention", keys: [
    Key(
      "ttl_seconds",
      .integer,
      meaning: "Best-effort sealed transcript age; history and unresolved evidence remain. "
        + "Defaults to fourteen days.",
    ),
    Key(
      "live_bytes_per_source", .integer,
      meaning: "Ceiling on one running worker's captured output.",
    ),
    Key("live_bytes_total", .integer, meaning: "Ceiling across all running workers."),
    Key(
      "live_mirror_bytes_per_source", .integer,
      meaning: "Ceiling on one worker's monitor mirror.",
    ),
    Key("live_mirror_bytes_total", .integer, meaning: "Ceiling across all mirrors."),
    Key(
      "sealed_bytes_total", .integer,
      meaning: "Ceiling on sealed output on disk; the oldest goes first.",
    ),
  ])

  private static let roles = Table("roles", keys: [
    Key("projects", .stringList, meaning: "Projects whose own cowork.toml may declare roles."),
  ])
}

// swiftlint:enable multiline_arguments
