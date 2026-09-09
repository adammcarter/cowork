import CoworkConfig
import CoworkRecords
import Foundation

extension Launcher {
  func detachedPlan(
    _ row: any CLIDescribing,
    _ request: LaunchRequest,
    rowID: String,
  ) async throws -> LaunchPlan {
    var plan = try await plan(row, request)
    if request.attachment(in: configuration, row: rowID) == .detached,
       request.provenance(in: configuration, row: rowID) == .explicit
    {
      guard let kernel = output as? any KernelOutputStoring else {
        throw LaunchRefusal.invalidChoice("detached.output_unavailable")
      }
      plan.spec.kernelStreams = try await kernel.kernelStreams(
        request.id, input: plan.spec.stdin ?? Data(),
      )
    }
    return plan
  }
}
