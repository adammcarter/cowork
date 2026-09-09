import CoworkRecords
import Foundation

/// One launched worker. Settlement follows consumption of the stream and any
/// process-group stop; no producer completion can seal ahead of the follower.
actor Run: LaunchHandle, ConversationInput {
  nonisolated let id: DispatchID
  private let handle: any ProcessHandle
  private let settler: Settler
  private let output: any OutputStoring
  private let records: (any RecordStoring)?
  private let notes: [String]
  private var capture: WorkerCapture
  private var savedContinuation: String?
  private var continuationFault: RecordStoreFailure?
  private var follower: Task<Void, Never>?
  private var timer: Task<Void, Never>?
  private var stopping: Task<Void, Never>?
  private var outputFault: OutputStoreFailure?
  private var stopFailed = false

  init(
    id: DispatchID,
    handle: any ProcessHandle,
    settler: Settler,
    output: any OutputStoring,
    records: (any RecordStoring)? = nil,
    capture: WorkerCapture = WorkerCapture(),
    notes: [String] = [],
  ) {
    self.records = records
    self.capture = capture
    self.notes = notes
    self.id = id
    self.handle = handle
    self.settler = settler
    self.output = output
  }

  func follow(
    timeout: Duration?,
    clock: any Clock<Duration>,
  ) {
    guard follower == nil else { return }
    follower = Task { await consume() }
    if let timeout {
      timer = Task {
        try? await clock.sleep(for: timeout)
        guard !Task.isCancelled else { return }
        await stop(with: Ending(
          state: .timedOut,
          at: Date(),
          reason: "timed out after \(timeout)",
        ))
      }
    }
  }

  private func consume() async {
    var ending: Ending?
    for await event in handle.events {
      switch event {
      case let .output(stream, data):
        await append(
          capture.consume(
            data,
            stream: stream,
          ),
          to: stream,
        )
        await saveContinuation()
      case .exited, .signalled:
        if ending == nil {
          let finalBytes = capture.finish()
          ending = Self.ending(event).map { capture.judge($0) }
          if let ending {
            _ = await settler.reserve(ending)
          }
          for stream in WorkerStream.allCases {
            await append(
              finalBytes[stream] ?? Data(),
              to: stream,
            )
          }
          await saveContinuation()
        }
        timer?.cancel()
      }
    }
    for (stream, bytes) in capture.finish() {
      await append(
        bytes,
        to: stream,
      )
    }
    await saveContinuation()
    await stopping?.value
    if let continuationFault {
      await settler.fail(.completion(continuationFault))
    } else if let ending {
      await settler.settle(
        ending,
        outputFault: outputFault,
        notes: notes,
      )
    }
  }

  private func append(_ data: Data, to stream: WorkerStream) async {
    guard !data.isEmpty else { return }
    do { try await output.append(
      data,
      to: stream,
      of: id,
    ) } catch {
      if outputFault == nil {
        outputFault = error
      }
    }
  }

  private func saveContinuation() async {
    guard let value = capture.continuation, value != savedContinuation, let records else { return }
    do {
      try await records.continueWith(
        value,
        for: id,
      )
      savedContinuation = value
    } catch { continuationFault = error }
  }

  private static func ending(_ event: ProcessEvent) -> Ending? {
    switch event {
    case let .exited(status):
      Ending(
        state: status == 0 ? .succeeded : .failed,
        at: Date(),
        exitStatus: status,
      )
    case let .signalled(signal):
      Ending(
        state: .failed,
        at: Date(),
        exitStatus: signal,
        reason: "signal \(signal)",
      )
    case .output:
      nil
    }
  }

  func send(_ frame: ConversationFrame) async throws(InputFailure) {
    guard let input = handle as? any ConversationInput else { throw .closed }
    try await input.send(frame)
  }

  func closeInput() async {
    await (handle as? any ConversationInput)?.closeInput()
  }

  func cancel() async {
    timer?.cancel()
    await stop(with: Ending(
      state: .cancelled,
      at: Date(),
      reason: "cancelled",
    ))
  }

  private func stop(with ending: Ending) async {
    if let stopping {
      await stopping.value
    } else {
      // Install the join before the first suspension, including reservation.
      let stopping = Task {
        do throws(SettlementFault) {
          guard try await settler.decide(ending) else { return }
          await handle.stop(gracePeriod: .seconds(2))
        } catch {
          stopFailed = true
          await settler.fail(error)
        }
      }
      self.stopping = stopping
      await stopping.value
    }
    guard !stopFailed else { return }
    await follower?.value
    await settler.settle(
      ending,
      outputFault: outputFault,
      notes: notes,
    )
  }

  func settled() async throws(SettlementFault) -> Ending {
    // The settlement gate itself joins the consumer and signal path; a failed
    // decision write must still be answerable while the worker remains live.
    try await settler.settled()
  }
}
