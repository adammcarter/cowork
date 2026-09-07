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
  private let coworkExecutable: String

  /// - Parameter coworkExecutable: the path of this cowork, for the built-in server.
  public init(coworkExecutable: String, filler: any TokenFilling = Substitution()) {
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
    let takesFlags = row.mcpArgs != nil || row.mcpServerArgs != nil
    guard takesFlags || row.mcpFile != nil else { throw .rowTakesNoServers }
    if let file = row.mcpFile, !workspaceProvisioned {
      throw .fileNeedsAProvisionedWorkspace(file: file)
    }

    var servers = [ResolvedToolServer(
      name: ResolvedToolServer.builtInName, command: coworkExecutable, args: ["worker"],
    )]
    var seen: Set<String> = [ResolvedToolServer.builtInName]
    for request in requests {
      guard seen.insert(request.name).inserted else { throw .namedTwice(request.name) }
      guard let declaration = declared[request.name] else { throw .notDeclared(request.name) }
      var environment = filler.fill(declaration.environment, with: values)
      for (name, value) in request.environment.sorted(by: { $0.key < $1.key }) {
        guard name.wholeMatch(of: /[A-Z_][A-Z0-9_]*/) != nil else {
          throw .invalidOverride(server: request.name, variable: name)
        }
        guard !ProtectedVariables.isProtected(name) else {
          throw .protectedOverride(server: request.name, variable: name)
        }
        environment[name] = filler.fill(value, with: values)
      }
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
