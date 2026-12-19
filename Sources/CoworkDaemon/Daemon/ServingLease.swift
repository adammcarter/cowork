import CoworkTransport

/// The two serving locks follow the address, not the longest worker.
/// Surrender is joined: a concurrent stop cannot release locks while retirement
/// is still closing the socket, nor close a successor's newly bound socket.
/// The note saying which process is serving goes with them, taken back while
/// both locks are still held, so no successor can have written its own yet.
actor ServingLease {
  private var configuration: (any LockHolding)?
  private var records: (any LockHolding)?
  private var note: String?
  private var noting: (any Detaching)?
  private var surrendering: Task<Void, Never>?

  func hold(
    configuration: any LockHolding,
    records: any LockHolding,
    noteAt note: String,
    writtenBy noting: any Detaching,
  ) {
    self.configuration = configuration
    self.records = records
    self.note = note
    self.noting = noting
  }

  func surrender(_ accepting: any Accepting) async {
    if let surrendering {
      await surrendering.value
      return
    }
    let configuration = configuration
    let records = records
    let note = note
    let noting = noting
    let task = Task {
      await accepting.release()
      // @use-case:daemon.detachment.the-serving-note-goes-with-the-daemon#withdrawn-before-the-locks
      if let note, let noting {
        await noting.withdrawServingProcess(at: note)
      }
      // @use-case:end daemon.detachment.the-serving-note-goes-with-the-daemon#withdrawn-before-the-locks
      await records?.release()
      await configuration?.release()
    }
    surrendering = task
    await task.value
  }
}
