//: @use-case:dispatch.tool_servers.each_harness_is_handed_a_server_the_way_it_takes_one
import CoworkKit
import Foundation
import Testing

/// Cowork knows FORMATS and never products, so the two harnesses that take an
/// MCP server take it two different ways and both are spelled in the row.
///
/// ```
///   claude   --mcp-config <file>            the file cowork wrote
///            --allowed-tools mcp__oracle    once per named server
///
///   codex    -c mcp_servers.oracle.command="…"     once per named server
///            -c mcp_servers.oracle.args=[…]
///            -c mcp_servers.oracle.env.K="v"       once per env entry
/// ```
///
/// Both shapes were measured against the real binaries on 2026-09-04, which is
/// why there are three fragment keys and not one. What is asserted here is that
/// cowork emits exactly what those runs proved a harness accepts.
@Suite
struct AToolServerReachesTheHarnessTheRowsOwnWayTests {

    private static let oracle = ToolServer(
        command: "/opt/homebrew/bin/oracle",
        arguments: ["--stdio"],
        environment: ["ORACLE_TRUST_MODE": "unsigned-dev", "ORACLE_SCOPE": "default"])
    private static let xcode = ToolServer(command: "/Users/x/.local/bin/xcode-mcp-bridge")

    private func descriptor(mcpArgs: [String] = [],
                            serverArgs: [String] = [],
                            envArgs: [String] = []) -> Descriptor {
        Descriptor(executable: "/bin/sh", arguments: ["run", "{task}"], taskDelivery: .argv,
                   mcpArguments: mcpArgs, mcpServerArguments: serverArgs,
                   mcpEnvironmentArguments: envArgs)
    }

    // MARK: The file harness

    @Test("a config-file harness is pointed at the file and permitted once per server")
    func theFileHarnessGetsBoth() {
        let invocation = Invocation.building(
            "work",
            with: descriptor(mcpArgs: ["--mcp-config", "{mcp_config}"],
                             serverArgs: ["--allowed-tools", "mcp__{mcp_name}"]),
            toolServers: [("oracle", Self.oracle), ("xcode", Self.xcode)],
            toolServerConfig: "/records/d1/mcp/servers.json")

        #expect(invocation.arguments == [
            "run", "work",
            "--mcp-config", "/records/d1/mcp/servers.json",
            "--allowed-tools", "mcp__oracle",
            "--allowed-tools", "mcp__xcode",
        ])
    }

    /// The measurement behind the second half of the feature: with a server
    /// loaded and NOT allowlisted, a real claude worker could list all of its
    /// tools and call none of them. A permit for each named server is the other
    /// output, and a build that emitted only the first would ship tools nobody
    /// can call.
    @Test("a server-wide permit is one element per server, not one per tool")
    func onePermitPerServer() {
        let invocation = Invocation.building(
            "work",
            with: descriptor(mcpArgs: ["--mcp-config", "{mcp_config}"],
                             serverArgs: ["--allowed-tools", "mcp__{mcp_name}"]),
            toolServers: [("oracle", Self.oracle)],
            toolServerConfig: "/c.json")
        #expect(invocation.arguments.filter { $0 == "--allowed-tools" }.count == 1)
        #expect(invocation.arguments.contains("mcp__oracle"))
    }

    // MARK: The repeated-flag harness

    /// Measured against the real `codex` binary on 2026-09-04: these exact
    /// bytes loaded the server, the model was offered `mcp__<name>`, and the
    /// tool was called and answered.
    @Test("a repeated-flag harness gets one pair per server and one per environment entry")
    func theRepeatedFlagHarnessGetsEveryPart() {
        let invocation = Invocation.building(
            "work",
            with: descriptor(
                serverArgs: ["-c", "mcp_servers.{mcp_name}.command={mcp_command}",
                             "-c", "mcp_servers.{mcp_name}.args={mcp_arguments}"],
                envArgs: ["-c", "mcp_servers.{mcp_name}.env.{mcp_env_key}={mcp_env_value}"]),
            toolServers: [("oracle", Self.oracle)])

        #expect(invocation.arguments == [
            "run", "work",
            "-c", #"mcp_servers.oracle.command="/opt/homebrew/bin/oracle""#,
            "-c", #"mcp_servers.oracle.args=["--stdio"]"#,
            // Sorted, so one configuration produces one argv twice running.
            "-c", #"mcp_servers.oracle.env.ORACLE_SCOPE="default""#,
            "-c", #"mcp_servers.oracle.env.ORACLE_TRUST_MODE="unsigned-dev""#,
        ])
    }

    /// **The one that would have shipped broken.** Foundation escapes `/` as
    /// `\/` by default, which is legal JSON and not a legal TOML escape.
    /// Measured: with the slashes escaped, codex exits 1 with `Error loading
    /// config.toml: invalid type: string` and nothing is ever spawned.
    @Test("a rendered path carries its slashes unescaped")
    func slashesSurvive() {
        let invocation = Invocation.building(
            "work",
            with: descriptor(serverArgs: ["-c", "s.{mcp_name}.command={mcp_command}"]),
            toolServers: [("oracle", Self.oracle)])
        #expect(invocation.arguments.contains(#"s.oracle.command="/opt/homebrew/bin/oracle""#))
        #expect(!invocation.arguments.contains { $0.contains(#"\/"#) })
    }

    @Test("an empty argument array is still rendered, as an empty array")
    func emptyArgumentsAreStillAnArray() {
        let invocation = Invocation.building(
            "work",
            with: descriptor(serverArgs: ["-c", "s.{mcp_name}.args={mcp_arguments}"]),
            toolServers: [("xcode", Self.xcode)])
        #expect(invocation.arguments.contains("-c"))
        #expect(invocation.arguments.contains("s.xcode.args=[]"))
    }

    /// A value carrying a quote, a backslash or a newline stays ONE value. The
    /// encoder is what guarantees it, rather than a quoting rule written here.
    @Test("a hostile value stays inside its own string")
    func hostileValuesAreEncoded() {
        let awkward = ToolServer(command: "/bin/sh",
                                 arguments: [#"a"b"#, "c\nd", #"e\f"#],
                                 environment: ["K": #"v" injected="#])
        let invocation = Invocation.building(
            "work",
            with: descriptor(serverArgs: ["-c", "s.{mcp_name}.args={mcp_arguments}"],
                             envArgs: ["-c", "s.{mcp_name}.env.{mcp_env_key}={mcp_env_value}"]),
            toolServers: [("s", awkward)])

        let rendered = invocation.arguments.joined(separator: " ")
        #expect(rendered.contains(#"["a\"b","c\nd","e\\f"]"#), "argv was \(invocation.arguments)")
        #expect(rendered.contains(#""v\" injected=""#), "argv was \(invocation.arguments)")
        // One element per declared element, whatever the values contain.
        #expect(invocation.arguments.count == 2 + 2 + 2)
    }

    // MARK: Ordering, and why it is last

    /// Measured 2026-09-04: claude's `--mcp-config` is variadic, so a bare token
    /// after it is swallowed. Every fragment cowork appends here ends in a flag
    /// or a flag-and-value pair, and putting the block LAST is what guarantees
    /// nothing of cowork's own can be eaten by it.
    @Test("the MCP block comes after every other array")
    func mcpIsLast() {
        let descriptor = Descriptor(
            executable: "/bin/sh", arguments: ["run", "{task}"], taskDelivery: .argv,
            standingFile: "{workspace}/.standing", standingArguments: ["--rules={standing_file}"],
            continuationField: "session_id",
            resumeArguments: ["--resume", "{resume}"],
            modelArguments: ["-m", "{model}"], effortArguments: ["--effort", "{effort}"],
            mcpArguments: ["--mcp-config", "{mcp_config}"])
        let invocation = Invocation.building(
            "work", with: descriptor,
            in: ResolvedWorkspace(path: "/w", identity: FileIdentity(device: 1, inode: 2)),
            standingCarrier: "/records/d1/standing/standing.md",
            resuming: "abc", model: "opus", effort: "high",
            toolServers: [("oracle", Self.oracle)],
            toolServerConfig: "/records/d1/mcp/servers.json")

        #expect(invocation.arguments.suffix(2) == ["--mcp-config", "/records/d1/mcp/servers.json"])
    }

    @Test("a dispatch that names no server adds nothing at all")
    func namingNoneAddsNothing() {
        let invocation = Invocation.building(
            "work",
            with: descriptor(mcpArgs: ["--mcp-config", "{mcp_config}"],
                             serverArgs: ["--allowed-tools", "mcp__{mcp_name}"]),
            toolServerConfig: "/never/written.json")
        #expect(invocation.arguments == ["run", "work"])
    }

    /// A row with no fragments is untouched even when servers are handed to it.
    /// The refusal for that combination lives at dispatch; what matters here is
    /// that rendering never invents an argument a row did not declare.
    @Test("a row that declares no fragment gets no argument")
    func anUnwiredRowIsUntouched() {
        let invocation = Invocation.building(
            "work", with: descriptor(),
            toolServers: [("oracle", Self.oracle)], toolServerConfig: "/c.json")
        #expect(invocation.arguments == ["run", "work"])
    }
}
//: @use-case:end dispatch.tool_servers.each_harness_is_handed_a_server_the_way_it_takes_one
