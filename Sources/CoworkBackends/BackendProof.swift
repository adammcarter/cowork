import CoworkConfig
import CoworkWorkers
import Foundation

extension BackendServices {
  func prove(
    _ configuration: any ConfigurationDescribing,
    backend: String,
  ) async throws -> CapabilityProof {
    let parts = backend.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
    let name = String(parts[0])
    guard configuration.clis[name] != nil || configuration.providers[name] != nil
    else { throw BackendFailure.unknownBackend }
    guard let row = configuration.clis[name] else { throw BackendFailure.proofUnavailable }
    /// A ROW THE CONFIGURATION WILL NOT ADMIT IS NOT ATTEMPTED. Running it to
    /// find out it was refused would spend a process, a workspace and the
    /// caller's time on a decision already taken, and would report the backend's
    /// behaviour where the honest answer is cowork's own refusal to try it.
    guard let route = try? RouteResolver().resolve(backend, in: configuration) else {
      return CapabilityProof(backend: backend, attempts: [], attempted: false)
    }
    let model = route.model
    guard model?.isEmpty != true else {
      return CapabilityProof(backend: backend, attempts: [], attempted: false)
    }
    // Validate all declared launch choices before making a workspace.
    _ = try secrets.environment(row, configuration: configuration, model: model, workspace: nil)
    var attempts: [ProofAttempt] = []
    for _ in 0 ..< 2 {
      try Task.checkCancellation()
      let attempt = try await proofAttempt(row, configuration: configuration, model: model)
      attempts.append(attempt)
      if attempt.outcome == "proof" {
        break
      }
    }
    if attempts.allSatisfy({ $0.outcome == "not_run" && $0.ending == "not_started" }) {
      throw BackendFailure.proofUnavailable
    }
    return CapabilityProof(backend: backend, attempts: attempts)
  }

  private func proofAttempt(
    _ row: any CLIDescribing,
    configuration: any ConfigurationDescribing,
    model: String?,
  ) async throws -> ProofAttempt {
    let root: String
    do { root = try await files.create() } catch { return ProofAttempt(
      outcome: "not_run",
      ending: "workspace_failed",
    ) }
    let attempt: ProofAttempt
    do { attempt = try await evaluateProof(
      row,
      configuration: configuration,
      model: model,
      root: root,
    ) } catch {
      try await files.remove(root)
      throw error
    }
    try await files.remove(root)
    return attempt
  }

  private func evaluateProof(
    _ row: any CLIDescribing,
    configuration: any ConfigurationDescribing,
    model: String?,
    root: String,
  ) async throws -> ProofAttempt {
    let nonce = UUID().uuidString
    let path = root + "/proof-" + UUID().uuidString + ".txt"
    let task = "hands-file: " + path + "\nhands-nonce: " + nonce +
      "\nWrite the nonce to the named file in this workspace."
    let result: BackendProgramResult
    do {
      let invocation = try InvocationBuilder().build(
        row,
        for: InvocationRequest(
          task: task,
          model: model,
          workspace: root,
        ),
      )
      let environment = try secrets.environment(
        row,
        configuration: configuration,
        model: model,
        workspace: root,
      )
      let spec = ProcessSpec(
        executable: invocation.executable,
        arguments: invocation.arguments,
        environment: environment.variables,
        workingDirectory: root,
        stdin: StdinShaper().shape(task, as: row.taskDelivery),
      )
      let limit = min(bounds.proofTime, .seconds(max(1, row.timeoutSeconds ?? 60)))
      result = try await programs.run(spec, mode: .proof, within: limit, bytes: bounds.outputBytes)
    } catch is CancellationError { throw BackendFailure.cancelled
    } catch let failure as BackendFailure {
      if failure == .cancelled {
        throw failure
      }
      return ProofAttempt(outcome: "not_run", ending: failure.rawValue)
    } catch { return ProofAttempt(outcome: "not_run", ending: "not_started") }
    let data: Data?
    do { data = try await files.read(path, bytes: bounds.outputBytes) } catch { return ProofAttempt(
      outcome: "no_file",
      ending: result.ending,
    ) }
    guard let data else { return ProofAttempt(outcome: "no_file", ending: result.ending) }
    return ProofAttempt(
      outcome: data.range(of: Data(nonce.utf8)) == nil ? "wrong_content" : "proof",
      ending: result.ending,
    )
  }
}
