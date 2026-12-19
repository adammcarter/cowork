import CoworkConfig
import CoworkContract
import Foundation

/// The one resolver.
///
/// Every worker whose carrier can hold a server, and whose program's MCP
/// client speaks the revision cowork serves, is handed the built-in `worker`
/// server first, whether or not its dispatch named one: it serves only
/// ask_parent, tell_parent and finish, for the one dispatch its environment
/// names, so a child can always reach its parent and nothing else. A program
/// on another revision, or one whose row says none, is never handed it: a
/// server it cannot speak to would only be refused, and where the row marks
/// servers required, take the whole worker down with it. A row with no
/// carrier, and a file row whose workspace cowork did not make, are handed
/// nothing rather than refused, until they are asked for a server.
public struct ToolServerResolver: ToolServerResolving {
  private let filler: any TokenFilling
  private let builtInEnvironment: [String: String]
  private let coworkExecutable: String

  /// - Parameter coworkExecutable: the path of this cowork, for the built-in server.
  public init(
    coworkExecutable: String,
    builtInEnvironment: [String: String] = [:],
    filler: any TokenFilling = Substitution(),
  ) {
    self.builtInEnvironment = builtInEnvironment
    self.coworkExecutable = coworkExecutable
    self.filler = filler
  }

  public func resolve(
    _ requests: [ToolServerRequest],
    for row: any CLIDescribing,
    declared: [String: any ToolServerDescribing],
    values: TokenValues,
    carrier: ToolServerCarrier,
  ) throws(ToolServerRefusal) -> ToolServerHandover {
    guard try carries(requests, on: row, through: carrier) else { return .none }
    // @use-case:workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#revision
    let talksBack = row.mcpProtocol == ToolServerRevision.served
    var servers = talksBack ? [ResolvedToolServer(
      name: ResolvedToolServer.builtInName,
      command: coworkExecutable,
      args: ["worker"],
      environment: builtInEnvironment,
    )] : []
    // @use-case:end workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#revision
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

    // @use-case:workers.tool-servers.a-variable-row-gets-its-servers-in-one-environment-variable#handover
    // A session's handshake carries its servers itself; the variable then
    // carries only the row's base.
    let environment = try variableEnvironment(
      row,
      servers: carrier == .sessionHandshake ? [] : servers,
    )
    guard !servers.isEmpty || !environment.isEmpty else { return .none }
    if carrier == .sessionHandshake || !environment.isEmpty {
      return ToolServerHandover(servers: servers, arguments: [], environment: environment)
    }
    // @use-case:end workers.tool-servers.a-variable-row-gets-its-servers-in-one-environment-variable#handover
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

  /// Whether this row's carrier can hold a server at all: a row that cannot is
  /// handed nothing, and refused only when the dispatch asked for a server.
  private func carries(
    _ requests: [ToolServerRequest], on row: any CLIDescribing, through carrier: ToolServerCarrier,
  ) throws(ToolServerRefusal) -> Bool {
    // @use-case:workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#carriers
    guard case let .row(workspaceProvisioned) = carrier else { return true }
    guard row.supportsToolServers else {
      guard requests.isEmpty else { throw .rowTakesNoServers }
      return false
    }
    // A file written into a workspace the caller chose would be cowork
    // writing into the caller's own tree.
    if let file = row.mcpFile, !workspaceProvisioned {
      guard requests.isEmpty else { throw .fileNeedsAProvisionedWorkspace(file: file) }
      return false
    }
    return true
    // @use-case:end workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#carriers
  }

  // @use-case:workers.tool-servers.a-variable-row-gets-its-servers-in-one-environment-variable#variable
  /// The one variable a row that reads its servers from configuration content
  /// is handed: its base object with the servers beside it. The name and base
  /// are checked again here, because a row need not have come from a loader.
  private func variableEnvironment(
    _ row: any CLIDescribing,
    servers: [ResolvedToolServer],
  ) throws(ToolServerRefusal) -> [String: String] {
    guard let variable = row.mcpVariable, let format = row.mcpVariableFormat else { return [:] }
    guard EnvironmentVariableName.isValid(variable),
          !ProtectedVariables.isProtected(variable)
    else {
      throw .unusableVariable(variable)
    }
    var base: [String: Any] = [:]
    if let text = row.mcpVariableBase {
      guard let object = ToolServerVariableFormat.baseObject(text) else {
        throw .unusableVariable(variable)
      }
      base = object
    }
    guard base[format.serversKey] == nil else { throw .unusableVariable(variable) }
    return [variable: ToolServerDocument.render(servers, as: format, beside: base)]
  }

  // @use-case:end workers.tool-servers.a-variable-row-gets-its-servers-in-one-environment-variable#variable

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
