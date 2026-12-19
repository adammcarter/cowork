import CoworkContract

struct DiagnosticObservation: Equatable {
  let completed: Bool
  let faulted: Bool

  init(_ record: Record) {
    completed = record.completion != nil
    faulted = record.settlementFault != nil
  }
}
