import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation

public func providerLauncher(
  configuration: any ConfigurationDescribing,
  relay: any ProviderRelaying,
  records: any RecordStoring,
  output: any OutputStoring,
) -> any Launching {
  ProviderLauncher(configuration: configuration, relay: relay, records: records, output: output)
}

struct ProviderLauncher: Launching {
  let configuration: any ConfigurationDescribing
  let relay: any ProviderRelaying
  let records: any RecordStoring
  let output: any OutputStoring

  func launch(
    _ request: LaunchRequest,
    as row: String,
  ) async throws(LaunchRefusal) -> any LaunchHandle {
    guard let provider = configuration.providers[row],
          let model = request.invocation.model
    else { throw .invalidChoice("backend.model_required") }
    guard request.toolServers.isEmpty, request.conversation == nil,
          request.invocation.resume == nil,
          request.invocation.effort == nil, request.provisionWorkspace != true,
          request.teardown == nil
    else { throw .invalidChoice("provider.unsupported_launch_choice") }
    let settlement = Settlements.recording(request.id, records: records, output: output)
    do {
      try await records.create(request.admittedRecord(
        backend: row,
        configuration: configuration,
        fingerprints: providerFingerprinter(),
        endpoint: true,
      ))
    } catch { throw .invalidChoice("provider.record_create_failed") }
    do { try await output.create(request.id) } catch {
      await settlement.settle(
        Ending(state: .failed, at: Date(), reason: "provider.output_create_failed"),
        outputFault: error,
        processObserved: false,
        containment: .unchecked,
        notes: [],
      )
      throw .invalidChoice("provider.output_create_failed")
    }
    let work = run(request, provider: provider, model: model, settlement: settlement)
    return ProviderLaunch(
      id: request.id,
      work: work,
      settlement: settlement,
      attachment: request.attachment(in: configuration, cli: nil),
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
        let bytes = try await relay.perform(
          provider,
          model: model,
          task: request.invocation.task,
          standing: request.standingText,
        )
        do throws(OutputStoreFailure) { try await output.append(bytes, to: .stdout, of: request.id)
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
        await settlement.settle(Ending(state: .succeeded, at: Date()), processObserved: false)
      } catch {
        let failure = error as? BackendFailure ?? (Task.isCancelled ? .cancelled : .noAnswer)
        let state: DispatchState = failure == .cancelled ? .cancelled :
          (failure == .timeout ? .timedOut : .failed)
        await settlement.settle(
          Ending(state: state, at: Date(), reason: failure.rawValue),
          processObserved: false,
        )
      }
    }
  }
}
