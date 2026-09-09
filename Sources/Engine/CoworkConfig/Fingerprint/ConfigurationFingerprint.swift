import CryptoKit
import Foundation

struct ConfigurationFingerprint: BackendFingerprinting {
  func fingerprint(_ name: String, in configuration: any ConfigurationDescribing) throws -> String {
    guard let row = configuration.clis[name] else { throw CocoaError(.coderValueNotFound) }
    var values = properties(row)
    values["name"] = name
    values["attachment"] = (row.attachment ?? configuration.general.attachment).rawValue
    values["providers"] = row.providers.sorted().map { name -> [String: String] in
      guard let provider = configuration.providers[name] else { return ["name": name] }
      return [
        "name": name,
        "kind": provider.kind.rawValue,
        "baseURL": provider.baseURL,
        "chatPath": provider.chatPath ?? "",
        "modelsPath": provider.modelsPath ?? "",
        "credential": provider.credential?.variable ?? "",
      ]
    }
    let data = try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys])
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  private func properties(_ row: any CLIDescribing) -> [String: Any] {
    var fields: [String: Any] = [
      "executable": row.executable,
      "args": row.args,
      "taskDelivery": row.taskDelivery.rawValue,
      "output": row.output.rawValue,
      "verdict": row.verdict.rawValue,
      "environment": row.environment,
    ]
    fields["modelArgs"] = row.modelArgs
    fields["effortArgs"] = row.effortArgs
    fields["workspaceArgs"] = row.workspaceArgs
    fields["resumeArgs"] = row.resumeArgs
    fields["credential"] = row.credential?.variable
    fields["credentialEnvironment"] = row.credentialEnvironment
    fields["timeoutSeconds"] = row.timeoutSeconds
    fields["standingFile"] = row.standingFile
    fields["standingArgs"] = row.standingArgs
    fields["continuationField"] = row.continuationField
    fields["mcpArgs"] = row.mcpArgs
    fields["mcpServerArgs"] = row.mcpServerArgs
    fields["mcpEnvArgs"] = row.mcpEnvArgs
    fields["mcpFile"] = row.mcpFile
    fields["mcpFileFormat"] = row.mcpFileFormat?.rawValue
    fields["models"] = row.models.map { ["source": $0.source.rawValue, "args": $0.args] }
    fields["isolation"] = row.isolation.map { ["variable": $0.variable, "seed": $0.seed] }
    fields["session"] = row.session.map(session)
    return fields
  }

  private func session(_ session: any SessionDescribing) -> [String: Any] {
    var fields: [String: Any] = ["protocol": session.protocolName.rawValue, "args": session.args]
    fields["resumeArgs"] = session.resumeArgs
    fields["driver"] = session.driver
    fields["turnSeconds"] = session.turnSeconds
    fields["inputWaitSeconds"] = session.inputWaitSeconds
    fields["totalSeconds"] = session.totalSeconds
    return fields
  }
}
