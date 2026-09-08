import Foundation

/// At most one suspended send per pipe reader.
struct PendingProcessOutput {
  let event: ProcessEvent
  let continuation: CheckedContinuation<Bool, Never>
}
