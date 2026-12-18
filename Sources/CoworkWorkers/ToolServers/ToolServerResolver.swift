import CoworkConfig
import Foundation

/// The one resolver.
///
/// A dispatch naming no servers gets nothing, not even the built-in one: a
/// worker that was not asked to use tools is not handed any. Naming any server
/// on a capable row adds the built-in `worker` server first, so a child can
/// always reach its parent.
public struct ToolServerResolver: ToolServerResolving {
  private let filler: any TokenFilling
  private let builtInEnvironment: [String: String]
  private let coworkExecutable: String
  private let builtInArguments: [String]

  /// - Parameters:
  ///   - coworkExecutable: the path of this cowork, for the built-in server.
  ///   - builtInArguments: what the built-in server is started with.
  public init(
    coworkExecutable: String,
    builtInArguments: [String] = ["worker"],
    builtInEnvironment: [String: String] = [:],
    filler: any TokenFilling = Substitution(),
  ) {
    self.builtInArguments = builtInArguments
    self.builtInEnvironment = builtInEnvironment
    self.coworkExecutable = coworkExecutable
    self.filler = filler
  }

  public func resolve(
    _ requests: [ToolServerRequest],
    for row: any CLIDescribing,
    declared: [String: any ToolServerDescribing],
    values: TokenValues,
    workspaceProvisioned: Bool,
  ) throws(ToolServerRefusal) -> ToolServerHandover {
    guard !requests.isEmpty else { return .none }
    guard row.supportsToolServers else { throw .rowTakesNoServers }
    if let file = row.mcpFile, !workspaceProvisioned {
      throw .fileNeedsAProvisionedWorkspace(file: file)
    }

    var servers = [ResolvedToolServer(
      name: ResolvedToolServer.builtInName,
      command: coworkExecutable,
      args: builtInArguments,
      environment: builtInEnvironment,
    )]
    var seen: Set<String> = [ResolvedToolServer.builtInName]
    for request in requests {
      guard seen.insert(request.name).inserted else { throw .namedTwice(request.name) }
      guard let declaration = declared[request.name] else { throw .notDeclared(request.name) }
      let environment = try environment(
        declaration.environment,
        overriding: request,
        values: values,
      )
      servers.append(ResolvedToolServer(
        name: request.name,
        command: declaration.command,
        args: filler.fill(declaration.args, with: values),
        environment: environment,
      ))
    }

    if let file = row.mcpFile, let format = row.mcpFileFormat {
      return ToolServerHandover(
        servers: servers,
        arguments: [],
        file: .init(relativePath: file, contents: ToolServerDocument.render(servers, as: format)),
      )
    }
    return ToolServerHandover(
      servers: servers,
      arguments: flagArguments(servers, row: row, values: values),
    )
  }

  /// Configured entries and overrides share the same final boundary check.
  private func environment(
    _ declared: [String: String], overriding request: ToolServerRequest, values: TokenValues,
  ) throws(ToolServerRefusal) -> [String: String] {
    var environment = filler.fill(declared, with: values)
    for (name, value) in request.environment {
      environment[name] = filler.fill(value, with: values)
    }
    for name in environment.keys.sorted() {
      guard EnvironmentVariableName.isValid(name) else {
        throw .invalidOverride(server: request.name, variable: name)
      }
      guard !ProtectedVariables.isProtected(name) else {
        throw .protectedOverride(server: request.name, variable: name)
      }
    }
    return environment
  }

  /// `mcp_args` once (with `{mcp_config}` left for the launcher to fill with the
  /// file it writes), `mcp_server_args` once per server, `mcp_env_args` once
  /// per env entry of each server.
  private func flagArguments(
    _ servers: [ResolvedToolServer], row: any CLIDescribing, values: TokenValues,
  ) -> [String] {
    var arguments = filler.fill(row.mcpArgs ?? [], with: values)
    for server in servers {
      var perServer = values
      perServer[.mcpName] = server.name
      perServer[.mcpCommand] = ToolServerDocument.tomlString(server.command)
      perServer[.mcpArguments] = ToolServerDocument.tomlArray(server.args)
      arguments += filler.fill(row.mcpServerArgs ?? [], with: perServer)
      for (name, value) in server.environment.sorted(by: { $0.key < $1.key }) {
        var perEntry = perServer
        perEntry[.mcpEnvKey] = name
        perEntry[.mcpEnvValue] = ToolServerDocument.tomlString(value)
        arguments += filler.fill(row.mcpEnvArgs ?? [], with: perEntry)
      }
    }
    return arguments
  }
}
