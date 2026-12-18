import CoworkDaemon
import CoworkMCP
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import Foundation

actor SessionDiagnostics: DiagnosticSampling {
  let daemon: any DaemonCalling
  let session: String
  private var observations: [DispatchID: DiagnosticObservation] = [:]
  private var configurationReported = false
  private var rolesReported = false
  private var scanToken: String?
  private var scanOffset: Int?

  /// `rolesReported` is true for a session that said its refused roles
  /// itself, as it started: they are not said again.
  init(
    daemon: any DaemonCalling,
    session: String,
    rolesReported: Bool = false,
  ) {
    self.daemon = daemon
    self.session = session
    self.rolesReported = rolesReported
  }

  func sample() async -> [any DiagnosticReporting] {
    var events: [SessionDiagnostic] = []
    if !configurationReported,
       let result = try? await daemon.call(.backends(
         request: UUID().uuidString,
         backend: nil,
       )),
       case let .backends(listing) = result
    {
      configurationReported = true
      events.append(.configurationLoaded(backends: listing.rows.count))
    }
    // A role file read and refused is a tool the user cannot find, with nothing
    // anywhere saying it was meant to be there. Said ONCE for the session: a
    // reader of a stream of diagnostics should not be told it every tick.
    if !rolesReported,
       let result = try? await daemon.call(.sessionRoles(request: UUID().uuidString)),
       case let .sessionRoles(snapshot) = result
    {
      rolesReported = true
      events += snapshot.warnings.map(SessionDiagnostic.refusing)
    }
    // One bounded page per sample; continue the snapshot on the next tick.
    guard !Task.isCancelled,
          let result = try? await daemon.call(.list(
            request: UUID().uuidString,
            filter: LedgerFilter(session: session),
            token: scanToken,
            offset: scanOffset,
            limit: 128,
          )), case let .listed(token, records, next, _) = result
    else {
      scanToken = nil
      scanOffset = nil
      return events
    }
    for record in records {
      events += observe(record)
    }
    if let next, next > (scanOffset ?? 0) {
      scanToken = token
      scanOffset = next
    } else {
      scanToken = nil
      scanOffset = nil
    }
    return events
  }

  private func observe(_ record: Record) -> [SessionDiagnostic] {
    let current = DiagnosticObservation(record)
    let previous = observations[record.id]
    guard previous != current else { return [] }
    observations[record.id] = current
    var events: [SessionDiagnostic] = []
    if current.faulted, previous?.faulted != true {
      events.append(.settlementFaulted(record.id))
    }
    if current.completed, previous?.completed != true, let ending = record.ending {
      if ending.state == .timedOut {
        events.append(.boundExpired(record.id))
      }
      events.append(.workerReaped(record.id, ending.state))
    } else if previous == nil {
      events.append(.workerSpawned(record.id))
    }
    return events
  }
}
