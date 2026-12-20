import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation

public func providerLauncher(
  configuration: any ConfigurationDescribing,
  relay: any ProviderRelaying,
  records: any RecordStoring,
  output: any OutputStoring,
  clock: any Clock<Duration> = ContinuousClock(),
) -> any Launching {
  ProviderLauncher(
    configuration: configuration,
    relay: relay,
    records: records,
    output: output,
    clock: clock,
  )
}

struct ProviderLauncher: Launching {
  let configuration: any ConfigurationDescribing
  let relay: any ProviderRelaying
  let records: any RecordStoring
  let output: any OutputStoring
  /// What a cancellation's grace for a late answer runs on.
  let clock: any Clock<Duration>

  func launch(
    _ request: LaunchRequest,
    as row: String,
  ) async throws(LaunchRefusal) -> any LaunchHandle {
    guard let provider = configuration.providers[row],
          let model = request.invocation.model
    else { throw .choice(.route(.modelRequired)) }
    guard request.toolServers.isEmpty, request.conversation == nil,
          request.invocation.resume == nil,
          request.invocation.effort == nil,
          request.teardown == nil
    else { throw .choice(.provider(.unsupportedLaunchChoice)) }
    // A workspace is the directory a worker is STARTED IN, and a model
    // dispatch starts none — so a caller-granted path is refused exactly as
    // `provisioned` is, and before anything exists to clean up. Narrowing this
    // to `provisioned` alone would admit a directory a model can do nothing
    // with and then have to describe it.
    guard request.provisionWorkspace != true, request.invocation.workspace == nil
    else { throw .choice(.provider(.workspaceRefused)) }
    let settlement = Settlements.recording(request.id, records: records, output: output)
    do {
      try await records.create(request.admittedRecord(
        backend: row,
        configuration: configuration,
        fingerprints: providerFingerprinter(),
        endpoint: true,
      ))
    } catch { throw .choice(.provider(.recordCreateFailed)) }
    do { try await output.create(request.id) } catch {
      await settlement.settle(
        Ending(state: .failed, at: Date(), reason: "provider.output_create_failed"),
        outputFault: error,
        processObserved: false,
        containment: .unchecked,
        notes: [],
      )
      throw .choice(.provider(.outputCreateFailed))
    }
    let work = run(request, provider: provider, model: model, settlement: settlement)
    return ProviderLaunch(
      id: request.id,
      work: work,
      settlement: settlement,
      attachment: request.attachment(in: configuration, cli: nil),
      clock: clock,
    )
  }

  private func run(
    _ request: LaunchRequest,
    provider: any ProviderDescribing,
    model: String,
    settlement: any Settling,
  ) -> Task<Void, Never> {
    Task {
      do {
        try Task.checkCancellation()
        let outcome = try await relay.perform(
          provider,
          model: model,
          task: request.invocation.task,
          // The endpoint's system slot is where standing prose already goes,
          // so cowork's own rule goes in front of it there too. A model
          // endpoint has no tool loop, so it is never handed the worker server.
          standing: DenialRule.ahead(of: request.standingText, talksBack: false),
        )
        await write(outcome, of: request.id, settlement: settlement)
      } catch {
        let failure = error as? BackendFailure ?? (Task.isCancelled ? .cancelled : .noAnswer)
        let state: DispatchState = failure == .cancelled ? .cancelled :
          (failure == .timeout ? .timedOut : .failed)
        await settlement.whenBeneathAStop(Self.stopClaims(retained: false))
        await settlement.settle(
          Ending(state: state, at: Date(), reason: failure.rawValue),
          processObserved: false,
        )
      }
    }
  }

  /// Write what the response produced, then settle beneath whatever ending
  /// already stands.
  private func write(
    _ outcome: EndpointOutcome,
    of id: DispatchID,
    settlement: any Settling,
  ) async {
    do throws(OutputStoreFailure) {
      if !outcome.answer.isEmpty {
        try await output.append(outcome.answer, to: .stdout, of: id)
      }
      if !outcome.refusal.isEmpty {
        try await output.append(outcome.refusal, to: .stderr, of: id)
      }
    } catch {
      await settlement.settle(
        Ending(state: .failed, at: Date(), reason: "provider.output_failed"),
        outputFault: error,
        processObserved: false,
        // An endpoint dispatch has no local process group to search, so
        // there is nothing to survey and nothing to claim.
        containment: .unchecked,
        notes: [],
      )
      return
    }
    let retained = !outcome.answer.isEmpty || !outcome.refusal.isEmpty
    // @use-case:backends.parity.an-endpoint-answer-rides-its-ending#answer
    // The judged message rides the ending, so a caller reading the record —
    // a finished task included — has the answer without reading the
    // transcript. Under an ending already claimed this ending is discarded,
    // so a late response never becomes a cancelled dispatch's answer.
    let ending = outcome.succeeded
      ? Ending(state: .succeeded, at: Date(), answer: outcome.message)
      : Ending(state: .failed, at: Date(), reason: outcome.reason, answer: outcome.message)
    // @use-case:end backends.parity.an-endpoint-answer-rides-its-ending#answer
    await settlement.whenBeneathAStop(Self.stopClaims(retained: retained))
    await settlement.settle(ending, processObserved: false, notes: outcome.notes)
  }

  /// What a response adds to the record when it lands beneath an ending
  /// cowork already claimed.
  ///
  /// A cancellation or a deadline says cowork stopped waiting and NOTHING
  /// about the provider: an HTTP request that may already have left the
  /// machine cannot be retracted by cancelling its client-side handle. Where a
  /// response landed anyway it is retained beneath that ending, and says so,
  /// so a reader can tell a transcript that arrived after the ending from one
  /// that arrived before it.
  ///
  /// The settlement judges whether a stop stood, in the same step as it
  /// writes the ending: asked separately first, a cancel claimed between the
  /// asking and the writing left a cancelled ending without its claim.
  private static func stopClaims(retained: Bool) -> [String] {
    ["endpoint.remote_outcome=unknown"] +
      (retained ? ["endpoint.late_response_retained"] : [])
  }
}
