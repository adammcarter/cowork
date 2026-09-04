//: @use-case:dispatch.tool_servers.the_owner_declares_a_server_and_a_dispatch_only_names_it
import CoworkKit
import Foundation
import Testing

/// A tool server is DECLARED by the owner, in his own global file, and a
/// dispatch may only NAME one.
///
/// ```
///   [mcp.oracle]                     the owner's file. a command, its
///   command = "/opt/homebrew/bin/oracle"   arguments, and an environment
///     [mcp.oracle.env]
///     ORACLE_TRUST_MODE = "unsigned-dev"
///
///   dispatch(tool_servers: ["oracle"])     a NAME, and never a definition
/// ```
///
/// **The whole of why it is shaped this way.** If a dispatch argument could
/// carry a command, an argument array or an environment, then any agent that can
/// dispatch — including one that has read a poisoned file — could make cowork run
/// anything as the user. That is the same answer ADR 006 clause 1 gives to
/// credentials (configuration stores REFERENCES, never values) and ADR 007
/// clause 5 gives to verdicts (configuration SELECTS a reviewed rule and can
/// never author one). Here it is a third time: configuration declares the
/// server, a dispatch selects one by name, and an unknown name is refused BY
/// NAME before anything is spawned.
///
/// This suite owns the LOAD half — the `[mcp.<name>]` table and the row keys
/// that carry a server to a worker. The dispatch half is
/// `AToolServerIsNamedAndNeverDefinedTests`.
@Suite
struct ADispatchNamesAToolServerAndNeverDefinesOneTests {

    private func read(_ text: String) throws -> Configuration {
        try Configuration.read(source: text)
    }

    /// A minimal row, so a test about `[mcp.*]` is not also a test about `[cli.*]`.
    private static let row = """
        [cli.zen]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        """

    // MARK: The table itself

    @Test("a declared server carries its command, its arguments and its environment")
    func declaredServerIsWholeTruth() throws {
        let configuration = try read("""
            \(Self.row)

            [mcp.oracle]
            command = "/bin/sh"
            args = ["-c", "true"]

              [mcp.oracle.env]
              ORACLE_TRUST_MODE = "unsigned-dev"
            """)

        let server = try #require(configuration.toolServers["oracle"])
        #expect(server.command == "/bin/sh")
        #expect(server.arguments == ["-c", "true"])
        #expect(server.environment == ["ORACLE_TRUST_MODE": "unsigned-dev"])
    }

    /// `args` is optional and defaults to empty, because a great many servers
    /// are a bare command. `env` is optional for the same reason.
    @Test("a server that is a bare command needs neither arguments nor an environment")
    func bareCommandIsWholeServer() throws {
        let configuration = try read("""
            \(Self.row)

            [mcp.xcode]
            command = "/bin/sh"
            """)

        let server = try #require(configuration.toolServers["xcode"])
        #expect(server.arguments.isEmpty)
        #expect(server.environment.isEmpty)
    }

    @Test("a server with no command is refused where it was written")
    func commandIsRequired() throws {
        #expect(throws: Configuration.Invalid.missingKey(table: "mcp.oracle", key: "command")) {
            try read("""
                \(Self.row)

                [mcp.oracle]
                args = ["--stdio"]
                """)
        }
    }

    /// The closed schema, said again for a new table: a key this build has
    /// never heard of would take effect as silence, and a user who wrote
    /// `commnd` or `url` would believe they had configured something.
    @Test(arguments: ["commnd", "url", "type", "transport", "headers"])
    func anUnknownKeyIsRefusedByName(_ key: String) throws {
        #expect(throws: Configuration.Invalid.unknownKey(table: "mcp.oracle", key: key)) {
            try read("""
                \(Self.row)

                [mcp.oracle]
                command = "/bin/sh"
                \(key) = "whatever"
                """)
        }
    }

    /// A server's name has to survive three renderings at once: a key in a JSON
    /// object, a segment of a dotted TOML path in one argv element, and the
    /// `mcp__<name>` an allowlist entry is spelt with. A name that cannot be
    /// all three is refused where it was written rather than escaped into
    /// something the harness would read differently.
    @Test(arguments: ["or acle", "or.acle", "or\"acle", "or/acle", "", "or\u{7}acle"])
    func aNameThatCannotBeOneServerIsRefused(_ name: String) throws {
        #expect(throws: (any Error).self) {
            try read("""
                \(Self.row)

                [mcp."\(name)"]
                command = "/bin/sh"
                """)
        }
    }

    @Test(arguments: ["oracle", "xcode-bridge", "use_cases", "a1"])
    func anOrdinaryNameIsAccepted(_ name: String) throws {
        let configuration = try read("""
            \(Self.row)

            [mcp."\(name)"]
            command = "/bin/sh"
            """)
        #expect(configuration.toolServers[name] != nil)
    }

    /// A server's environment goes through exactly the locks a `[cli.*.env]`
    /// entry goes through, and for the same two reasons: ADR 006 clause 6 keeps
    /// a row from deciding what runs, and clause 1 keeps a literal secret out of
    /// a file the user may commit.
    @Test(arguments: ["PATH", "HOME", "DYLD_INSERT_LIBRARIES"])
    func aProtectedEnvironmentKeyIsRefused(_ key: String) throws {
        #expect(throws: Configuration.Invalid.protectedEnvironmentKey(
            table: "mcp.oracle.env", key: key)) {
            try read("""
                \(Self.row)

                [mcp.oracle]
                command = "/bin/sh"

                  [mcp.oracle.env]
                  \(key) = "/anything"
                """)
        }
    }

    @Test("a secret written into a server's environment is refused by the name it was written under")
    func aCredentialShapedEnvironmentKeyIsRefused() throws {
        #expect(throws: (any Error).self) {
            try read("""
                \(Self.row)

                [mcp.oracle]
                command = "/bin/sh"

                  [mcp.oracle.env]
                  ORACLE_API_KEY = "sk-not-a-real-secret"
                """)
        }
    }

    /// A command that cannot be frozen to an absolute pathname leaves the
    /// server out of `toolServers` and named in `unrunnableToolServers` with its
    /// reason — exactly as an unresolvable `[cli.*]` executable leaves the row
    /// out of `backends`. The FILE still loads: a user with two servers must not
    /// lose the one that works because the other names a command that is not
    /// there.
    @Test("a server whose command cannot be resolved keeps its name and its reason")
    func anUnresolvableCommandIsReported() throws {
        let configuration = try read("""
            \(Self.row)

            [mcp.oracle]
            command = "/bin/sh"

            [mcp.ghost]
            command = "definitely-not-on-any-path-\(UUID().uuidString)"
            """)

        #expect(configuration.toolServers["oracle"] != nil)
        #expect(configuration.toolServers["ghost"] == nil)
        #expect(configuration.unrunnableToolServers["ghost"] != nil)
    }

    // MARK: The row keys that carry a server to a worker

    /// The three fragments, and what each one is repeated over.
    ///
    /// ```
    ///   mcp_args         ONCE per dispatch          {mcp_config}
    ///   mcp_server_args  ONCE PER NAMED SERVER      {mcp_name} {mcp_command} {mcp_arguments}
    ///   mcp_env_args     ONCE PER ENV ENTRY         {mcp_name} {mcp_env_key} {mcp_env_value}
    /// ```
    @Test("a row declares how its harness is handed a server")
    func aRowDeclaresItsHarnessesGrammar() throws {
        let configuration = try read("""
            [cli.claude]
            executable = "/bin/sh"
            args = ["run", "{task}"]
            task_delivery = "argv"
            mcp_args = ["--mcp-config", "{mcp_config}"]
            mcp_server_args = ["--allowed-tools", "mcp__{mcp_name}"]
            """)

        let row = try #require(configuration.backends["claude"])
        #expect(row.mcpArguments == ["--mcp-config", "{mcp_config}"])
        #expect(row.mcpServerArguments == ["--allowed-tools", "mcp__{mcp_name}"])
        #expect(row.takesToolServers)
    }

    @Test("a row that declares no mcp key takes no tool server")
    func aSilentRowTakesNone() throws {
        let configuration = try read(Self.row)
        let row = try #require(configuration.backends["zen"])
        #expect(!row.takesToolServers)
        #expect(row.mcpArguments.isEmpty)
        #expect(row.mcpServerArguments.isEmpty)
        #expect(row.mcpEnvironmentArguments.isEmpty)
    }

    /// A flag pointing at nothing, refused at LOAD — beside `resume_args` that
    /// names no `{resume}` and `model_args` that names no `{model}`, and for the
    /// reason both of those are refused there: such a row satisfies "the key is
    /// present" perfectly well and then hands the worker a flag pointing at
    /// whatever came next in the argv.
    @Test(arguments: [#"["--mcp-config"]"#, "[]", #"["--mcp-config", "{mcp_name}"]"#])
    func mcpArgsThatNameNoConfigAreRefused(_ spelling: String) throws {
        #expect(throws: Configuration.Invalid.mcpArgsNameNoConfig(table: "cli.zen")) {
            try read("""
                \(Self.row)
                mcp_args = \(spelling)
                """)
        }
    }

    /// A per-server fragment with no `{mcp_name}` in it would be repeated once
    /// per server and produce N identical elements — a fragment that cannot say
    /// which server it is about.
    @Test(arguments: [#"["--allowed-tools"]"#, "[]", #"["-c", "mcp_servers.x.command={mcp_command}"]"#])
    func mcpServerArgsThatNameNoServerAreRefused(_ spelling: String) throws {
        #expect(throws: Configuration.Invalid.mcpServerArgsNameNoServer(table: "cli.zen")) {
            try read("""
                \(Self.row)
                mcp_args = ["--mcp-config", "{mcp_config}"]
                mcp_server_args = \(spelling)
                """)
        }
    }

    @Test(arguments: [
        #"["-c", "mcp_servers.{mcp_name}.env.{mcp_env_key}=x"]"#,
        #"["-c", "mcp_servers.{mcp_name}.env.k={mcp_env_value}"]"#,
        #"["-c", "{mcp_env_key}={mcp_env_value}"]"#,
    ])
    func mcpEnvArgsThatCannotCarryOneEntryAreRefused(_ spelling: String) throws {
        #expect(throws: Configuration.Invalid.mcpEnvArgsNameNoEntry(table: "cli.zen")) {
            try read("""
                \(Self.row)
                mcp_server_args = ["-c", "mcp_servers.{mcp_name}.command={mcp_command}"]
                mcp_env_args = \(spelling)
                """)
        }
    }

    /// An environment for servers this row could never load. On its own it is a
    /// key that does nothing; refused at load, it is a row that cannot be
    /// misread.
    @Test("an environment fragment with no server fragment beside it is refused")
    func mcpEnvArgsWithoutServerArgsAreRefused() throws {
        #expect(throws: Configuration.Invalid.mcpEnvArgsWithoutServerArgs(table: "cli.zen")) {
            try read("""
                \(Self.row)
                mcp_args = ["--mcp-config", "{mcp_config}"]
                mcp_env_args = ["-c", "e.{mcp_name}.{mcp_env_key}={mcp_env_value}"]
                """)
        }
    }

    /// THE ONE THAT MATTERS MOST. A row may only take a tool server if it has a
    /// way to LOAD one, and there are exactly two: a config file
    /// (`mcp_args`), or a per-server fragment that names `{mcp_command}`.
    ///
    /// A row with only `mcp_server_args = ["--allowed-tools", "mcp__{mcp_name}"]`
    /// permits a server nothing ever started. The worker then reports the model
    /// being unhelpful about a tool that was never there, which is the failure
    /// mode this whole feature exists to remove.
    @Test("a row that could permit a server but never load one is refused")
    func aRowThatCannotLoadAServerIsRefused() throws {
        #expect(throws: Configuration.Invalid.mcpServersCannotBeLoaded(table: "cli.zen")) {
            try read("""
                \(Self.row)
                mcp_server_args = ["--allowed-tools", "mcp__{mcp_name}"]
                """)
        }
    }

    @Test("a per-server fragment that names the command loads a server without a config file")
    func aCommandBearingFragmentLoadsOnItsOwn() throws {
        let configuration = try read("""
            \(Self.row)
            mcp_server_args = ["-c", "mcp_servers.{mcp_name}.command={mcp_command}",
                               "-c", "mcp_servers.{mcp_name}.args={mcp_arguments}"]
            """)
        let row = try #require(configuration.backends["zen"])
        #expect(row.takesToolServers)
    }
}
//: @use-case:end dispatch.tool_servers.the_owner_declares_a_server_and_a_dispatch_only_names_it
