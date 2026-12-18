import CoworkBackends
import CoworkConfig
import CoworkFailures
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import CoworkWorkers
import Foundation

extension Daemon {
  /// EVERY ENDING CLAIMED AND MADE DURABLE BEFORE ANY WORKER IS SIGNALLED, so
  /// a caller reads cowork's own ending rather than the failure cowork's own
  /// signal would otherwise have produced. All of them, then all the signals:
  /// a worker that wedges on the way out must not leave the ones behind it
  /// unclaimed.
  func drain(because reason: String) async -> Departure {
    await attachments.launchesComplete()
    await attachments.beginDrain()
    let holding = await attachments.everything
    let now = await wall.date
    var failed: [RecordStoreFailure] = []
    var persisted: [HeldDispatch] = []
    for dispatch in holding {
      if let facts = try? await records.read(dispatch.id)?.launchFacts,
         facts.workers == "detached", facts.attachmentProvenance == .explicit
      {
        await ownership.release(dispatch.id)
        await attachments.finished(dispatch.id)
        continue
      }
      do {
        try await records.end(
          dispatch.id, with: Ending(state: .cancelled, at: now, reason: reason),
        )
      } catch RecordStoreFailure.alreadyEnded {
        // The existing durable ending also authorizes joining this worker.
      } catch {
        failed.append(error)
        continue
      }
      persisted.append(dispatch)
    }
    await withTaskGroup(of: Void.self) { group in
      for dispatch in persisted {
        group.addTask {
          await dispatch.handle?.cancel()
          if let handle = dispatch.handle {
            await finish(handle)
          }
        }
      }
    }
    for dispatch in persisted {
      await attachments.finished(dispatch.id)
    }
    // Keep failed writes accounted for, but first honor every successful claim.
    if !failed.isEmpty {
      return .refused(
        message: failed.map { FailureLine.of(SettlementFault.ending($0)) }
          .joined(separator: "\n"),
        status: 74,
      )
    }
    if let fault = await attachments.settlementFault {
      return .refused(fault, status: 74)
    }
    return .stopped
  }

  func finish(_ handle: any LaunchHandle) async {
    do {
      let ending = try await handle.settled()
      await waits.settled(handle.id, with: ending)
      // The stop owns claims until every cancellation has finished.
      guard await !attachments.stopping else { return }
      await finished(handle.id)
    } catch {
      await waits.faulted(handle.id, with: error)
      await attachments.faulted(handle.id, with: error)
    }
  }
}
