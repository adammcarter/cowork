import CoworkTransport

/// The two serving locks follow the address, not the longest worker.
/// Surrender is joined: a concurrent stop cannot release locks while retirement
/// is still closing the socket, nor close a successor's newly bound socket.
actor ServingLease {
  private var configuration: (any LockHolding)?
  private var records: (any LockHolding)?
  private var surrendering: Task<Void, Never>?

  func hold(configuration: any LockHolding, records: any LockHolding) {
    self.configuration = configuration
    self.records = records
  }

  func surrender(_ accepting: any Accepting) async {
    if let surrendering {
      await surrendering.value
      return
    }
    let configuration = configuration
    let records = records
    let task = Task {
      await accepting.release()
      await records?.release()
      await configuration?.release()
    }
    surrendering = task
    await task.value
  }
}
