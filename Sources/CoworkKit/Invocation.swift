import Foundation

/// Exactly how a worker is launched: the executable, the argument array,
/// whatever goes on its stdin, the environment entries this backend adds, and
/// where its standing prose was put. Nothing here is ever parsed as command
/// text — arguments are an array and stay one (ADR 007 clause 3).
public struct Invocation: Equatable, Sendable {
    /// The explicit path to run. It travels with the arguments because an
    /// invocation missing it is not one — nobody downstream can launch it, and
    /// nothing would notice it had gone.
    public let executable: String
    /// Which file the snapshot admitted at `executable`, carried here so the
    /// spawn seam can re-verify it without reaching back for a descriptor it
    /// does not have (ADR 007 clause 10).
    ///
    /// `nil` means no identity was recorded, and the seam then has nothing to
    /// compare — it still re-checks that the image is an executable regular
    /// file, which is the half of the clause that needs no baseline.
    public let executableIdentity: FileIdentity?
    public let arguments: [String]
    /// Written to the child's stdin, then closed. `nil` means nothing is
    /// written, which is the case for a backend taking its task as an argument.
    public let stdin: Data?
    public let environment: [String: String]
    /// The file this dispatch's standing prose belongs in, already resolved.
    /// `nil` when the backend carries standing instructions another way, or
    /// when there are none.
    public let standingFile: String?

    public init(
        executable: String,
        executableIdentity: FileIdentity? = nil,
        arguments: [String],
        stdin: Data? = nil,
        environment: [String: String] = [:],
        standingFile: String? = nil
    ) {
        self.executable = executable
        self.executableIdentity = executableIdentity
        self.arguments = arguments
        self.stdin = stdin
        self.environment = environment
        self.standingFile = standingFile
    }

    /// The argument that means "the task goes here". Substitution is
    /// whole-element: an argument that *is* this token is replaced, and one
    /// that merely contains it is left verbatim. That is what makes a task
    /// value unable to add an argument or become a command — the array
    /// structure is fixed before any task is seen.
    static let taskToken = "{task}"
    /// The same rule, for the directory a worker is given.
    static let workspaceToken = "{workspace}"
    /// The carrier a worker is pointed at — and the ONE substitution here that
    /// is a SUBSTRING one.
    ///
    /// `["--rules={standing_file}"]` is an ordinary spelling of the same flag,
    /// and a whole-element rule would silently leave it verbatim in the argv of
    /// a worker that then reads a file called `{standing_file}`. The task and
    /// the workspace stay whole-element for the opposite reason: those values
    /// come from a CALLER, and whole-element substitution is what stops one
    /// adding an argument.
    static let standingFileToken = "{standing_file}"
    /// The handle a follow-up sends back, and whole-element like the task for
    /// the same reason: the value is opaque bytes a predecessor's worker chose,
    /// and whole-element substitution is what stops one adding an argument.
    static let resumeToken = "{resume}"
    /// The model a caller named at dispatch time — meaningful in `model_args`
    /// and NOWHERE else, and the second SUBSTRING substitution here.
    ///
    /// Substring because `["-m", "opencode/{model}"]` is the whole point: that
    /// prefix is the row author's own confinement of a caller-supplied value,
    /// and a whole-element rule could not express it. Substring substitution
    /// cannot endanger the array — replacing bytes inside one element cannot
    /// produce a second element — so one declared argument still yields exactly
    /// one argv element.
    static let modelToken = "{model}"
    /// How hard the worker should think, named at dispatch time — meaningful in
    /// `effort_args` and nowhere else.
    ///
    /// The model's twin in every respect, and a separate token rather than a
    /// second use of `{model}` because they are two independent choices: the
    /// same model runs at several efforts and the same effort applies to
    /// several models. A row that baked one in was a row per PAIR, which is how
    /// six codex rows came to differ in two values and repeat twenty arguments.
    ///
    /// Substring, like the model, so `["-c", "model_reasoning_effort={effort}"]`
    /// works — that shape is the whole point, since this value arrives as part
    /// of a larger argument rather than as one of its own. Replacing bytes
    /// inside one element cannot produce a second element, so one declared
    /// argument still yields exactly one argv element.
    static let effortToken = "{effort}"
    /// The per-dispatch MCP config file cowork wrote — meaningful in `mcp_args`
    /// and nowhere else. Substring, like `{standing_file}`, because
    /// `["--mcp-config={mcp_config}"]` is an ordinary spelling of the flag.
    static let mcpConfigToken = "{mcp_config}"
    /// The name of ONE named tool server. Meaningful in `mcp_server_args` and
    /// `mcp_env_args`, both of which are rendered once per server.
    ///
    /// The value is never caller-supplied text: it is a key of `[mcp.*]` the
    /// owner wrote, already narrowed at load to letters, digits, `_` and `-`
    /// (`ToolServer.canBeOneServer`) precisely so it can be spliced into a JSON
    /// object key, a dotted TOML path and an `mcp__<name>` allowlist entry
    /// without meaning three different things.
    static let mcpNameToken = "{mcp_name}"
    /// That server's program, rendered as a JSON string — which is also a TOML
    /// basic string, and that coincidence is what lets ONE rendering serve both
    /// a config file and a `-c key=value` override.
    static let mcpCommandToken = "{mcp_command}"
    /// That server's argument array, rendered as a JSON array of strings —
    /// which is also a TOML array of strings, for the same reason.
    static let mcpArgumentsToken = "{mcp_arguments}"
    /// One environment entry's name, rendered bare. It is a key of
    /// `[mcp.*.env]`, and the row splices it into a dotted path.
    static let mcpEnvironmentKeyToken = "{mcp_env_key}"
    /// That entry's value, rendered as a JSON string.
    static let mcpEnvironmentValueToken = "{mcp_env_value}"

    /// How every MCP value cowork substitutes is rendered: JSON, with slashes
    /// left alone.
    ///
    /// ONE rendering for two very different destinations, and it works because
    /// of an exact overlap rather than a hope: a JSON string is a TOML basic
    /// string and a JSON array of strings is a TOML array of strings, so the
    /// same bytes are correct inside the config file cowork writes and inside a
    /// `-c mcp_servers.x.command=…` override.
    ///
    /// **`withoutEscapingSlashes` is load-bearing, not tidiness.** Foundation's
    /// default escapes `/` as `\/`, which is legal JSON and NOT a legal TOML
    /// escape. Measured 2026-09-04 against the real `codex` binary: with the
    /// slashes escaped it exits 1 with `Error loading config.toml: invalid type:
    /// string` — the value falls out of TOML parsing and is taken as a raw
    /// literal, quotes and backslashes included, so nothing is ever spawned.
    static func mcpRendered(_ value: some Encodable) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        // A String or an array of Strings is always representable; a throw here
        // would mean Foundation itself is broken rather than a value being
        // unencodable.
        return String(decoding: try! encoder.encode(value), as: UTF8.self)
    }

    /// Build the invocation this descriptor makes of this task, in this
    /// workspace, pointing at this dispatch's standing carrier.
    ///
    /// `carrier` is the path COWORK created under its own records root, and
    /// never the row's declared `standing_file` value — that one is
    /// presence-signalling, and a worker pointed at it would be pointed into
    /// the caller's tree.
    public static func building(
        _ task: String,
        with descriptor: Descriptor,
        in workspace: ResolvedWorkspace? = nil,
        standingCarrier carrier: String? = nil,
        resuming handle: String? = nil,
        model: String? = nil,
        effort: String? = nil,
        toolServers: [(name: String, server: ToolServer)] = [],
        toolServerConfig: String? = nil,
        /// The dispatch's own words, filled into the row's environment — the
        /// same standard `args` has always kept, applied to every other
        /// owner-authored value. `none` leaves every token as written.
        tokens: DispatchTokens = .none
    ) -> Invocation {
        var arguments: [String]
        var stdin: Data?

        switch descriptor.taskDelivery {
        case .argv:
            arguments = descriptor.arguments.map { $0 == taskToken ? task : $0 }
        case .stdinRaw:
            // The arguments are left exactly as declared: the task has already
            // been delivered, and substituting it here too would send it twice.
            arguments = descriptor.arguments
            stdin = Data(task.utf8)
        case .stdinJSONStreamUser:
            // The arguments are left exactly as declared: the task rides in a
            // JSON user-message envelope on stdin, and substituting it into
            // argv as well would deliver it twice — and, worse, would let a
            // hostile task add an argv element. The envelope is encoded as
            // real JSON so quotes, newlines, backslashes and a forged
            // `{"type":"result",...}` substring stay one text field.
            arguments = descriptor.arguments
            stdin = Self.streamJSONUserEnvelope(carrying: task)
        }

        // OUTSIDE the delivery switch, and that is the whole of what makes this
        // work for the backend the user most wants it for. The `stdin_raw`
        // branch above takes the argv EXACTLY AS DECLARED — codex is a
        // `stdin_raw` row — so a `{model}` substituted where `{task}` is would
        // be silently skipped there and the token would reach the worker
        // verbatim.
        //
        // FIRST of the conditional arrays, and stated rather than left to
        // whoever wrote the launch: the model selects WHICH WORKER RUNS, where
        // the three below qualify a run whose model is already chosen. Ordering
        // is observable to a real agent, so two builds that chose differently
        // would be two products.
        //
        // Only when there is a model to name, on the rule every array here
        // keeps: a flag with nothing after it is worse than no flag at all.
        if let model, !descriptor.modelArguments.isEmpty {
            arguments += descriptor.modelArguments.map {
                // Rendered from the DECLARED argument and never from anything
                // already rendered, so an inserted value is opaque: never
                // re-scanned, never recursively expanded, never able to become
                // another token. A model whose bytes are `{task}` reaches the
                // worker as `{task}`.
                $0.replacingOccurrences(of: modelToken, with: model)
            }
        }

        // Straight after the model, and for the same reason the model comes
        // first: these two together say WHICH WORKER RUNS, and the arrays below
        // qualify a run whose worker is already chosen. Ordering is observable
        // to a real agent, so it is decided here rather than left to whoever
        // wrote the launch.
        //
        // Only when there is an effort to name, on the rule every array here
        // keeps: a flag with nothing after it is worse than no flag at all.
        if let effort, !descriptor.effortArguments.isEmpty {
            arguments += descriptor.effortArguments.map {
                // Rendered from the DECLARED argument, never from anything
                // already rendered, so an inserted value is opaque: never
                // re-scanned and never able to become another token. An effort
                // whose bytes are `{model}` reaches the worker as `{model}`.
                $0.replacingOccurrences(of: effortToken, with: effort)
            }
        }

        // Only when there is a workspace to name. A flag with nothing after it
        // is worse than no flag at all.
        if let workspace, !descriptor.workspaceArguments.isEmpty {
            arguments += descriptor.workspaceArguments.map {
                $0 == workspaceToken ? workspace.canonicalPath : $0
            }
        }

        // AFTER the workspace arguments, which is a decision rather than an
        // accident of where the code sits: ordering is observable to a real
        // agent, so leaving it to whoever wrote the launch would make two builds
        // two products. Only when there is a handle to send — a resume flag with
        // nothing after it would have the agent read the next argument as its
        // handle.
        if let handle, !descriptor.resumeArguments.isEmpty {
            arguments += descriptor.resumeArguments.map { $0 == resumeToken ? handle : $0 }
        }

        // Only when there is a carrier to name, on the same rule the workspace
        // arguments keep: a flag with nothing after it is worse than no flag.
        // Beside the task rather than in place of it — the worker still has the
        // work it was given.
        if let carrier, !descriptor.standingArguments.isEmpty {
            arguments += descriptor.standingArguments.map {
                $0.replacingOccurrences(of: standingFileToken, with: carrier)
            }
        }

        // LAST OF EVERY ARRAY, and that is a decision with a measurement behind
        // it rather than an accident of where the code sits.
        //
        // Measured 2026-09-04: claude's `--mcp-config` is VARIADIC, so a bare
        // token appearing after it is swallowed as another config. Everything
        // cowork appends here ends in a flag or a flag-and-value pair, so
        // putting this block last is the only ordering in which cowork can
        // guarantee nothing of its own is eaten. Put it earlier and a row whose
        // resume or standing fragment ends in a bare value would silently lose
        // it — a follow-up that rejoined no thread, reported as a follow-up.
        if !toolServers.isEmpty {
            // The file first, because it is what LOADS the servers the
            // per-server fragments then talk about.
            if let toolServerConfig, !descriptor.mcpArguments.isEmpty {
                arguments += descriptor.mcpArguments.map {
                    $0.replacingOccurrences(of: mcpConfigToken, with: toolServerConfig)
                }
            }
            // In the order the CALLER named them, and each server's own
            // environment entries immediately after it. Ordering is observable
            // to a real agent, so it is decided here rather than left to
            // whatever order a dictionary happened to produce.
            for (name, server) in toolServers {
                if !descriptor.mcpServerArguments.isEmpty {
                    arguments += descriptor.mcpServerArguments.map { declared in
                        // Rendered from the DECLARED argument every time and
                        // never from anything already rendered, so a substituted
                        // value is opaque: never re-scanned, never able to become
                        // another token. A server whose command contained
                        // `{mcp_name}` would reach the harness as those bytes.
                        declared
                            .replacingOccurrences(of: mcpNameToken, with: name)
                            .replacingOccurrences(of: mcpCommandToken,
                                                  with: mcpRendered(server.command))
                            .replacingOccurrences(of: mcpArgumentsToken,
                                                  with: mcpRendered(server.arguments))
                    }
                }
                guard !descriptor.mcpEnvironmentArguments.isEmpty else { continue }
                // Sorted, so one configuration produces one argv twice running.
                // A dictionary's order is not a fact about the file, and an argv
                // that moved between launches would make two identical dispatches
                // two different snapshots.
                for key in server.environment.keys.sorted() {
                    let value = server.environment[key] ?? ""
                    arguments += descriptor.mcpEnvironmentArguments.map { declared in
                        declared
                            .replacingOccurrences(of: mcpNameToken, with: name)
                            .replacingOccurrences(of: mcpEnvironmentKeyToken, with: key)
                            .replacingOccurrences(of: mcpEnvironmentValueToken,
                                                  with: mcpRendered(value))
                    }
                }
            }
        }

        return Invocation(
            executable: descriptor.executable,
            executableIdentity: descriptor.executableIdentity,
            arguments: arguments,
            stdin: stdin,
            environment: tokens.fill(descriptor.environment),
            standingFile: descriptor.standingFile.map { declared in
                guard let workspace else { return declared }
                return declared.replacingOccurrences(of: workspaceToken, with: workspace.canonicalPath)
            })
    }

    /// One newline-terminated stream-json user frame carrying `task` as the
    /// sole text content of a user message.
    ///
    /// Built with a real encoder so the task cannot break out of its field:
    /// every special character is escaped inside one JSON string, and a
    /// substring that looks like a result object stays a substring.
    private static func streamJSONUserEnvelope(carrying task: String) -> Data {
        struct Envelope: Encodable {
            struct Message: Encodable {
                let role = "user"
                let content: String
            }
            let type = "user"
            let message: Message
        }
        // A task is opaque text, never structure. Encoding cannot fail for a
        // plain String payload; a trap here would mean Foundation itself is
        // broken rather than a caller-supplied value being unrepresentable.
        var body = try! JSONEncoder().encode(Envelope(message: .init(content: task)))
        body.append(0x0A)
        return body
    }

    /// This invocation laid over a base environment, the backend's own entries
    /// winning.
    ///
    /// **A row cannot use this to choose which program runs, and must not be
    /// able to.** `PATH` is in `ChildEnvironment.protectedExactly` — refused at
    /// config load and filtered again at environment-build time — precisely so
    /// a backend cannot put its own bin directory at the head of it. This method
    /// is also unreachable in production: the child environment is built only
    /// through `ChildEnvironment.built(declaring:)`, which applies that filter.
    ///
    /// The comment that used to sit here described the forbidden behaviour as a
    /// feature, which is how somebody later "restores" it. The design (v3) said
    /// the method goes or its comment does; the method still has a shipped test
    /// standing on it, so the comment went.
    public func overriding(_ base: [String: String]) -> Invocation {
        Invocation(executable: executable, executableIdentity: executableIdentity,
                   arguments: arguments, stdin: stdin,
                   environment: base.merging(environment) { _, backend in backend },
                   standingFile: standingFile)
    }
}
