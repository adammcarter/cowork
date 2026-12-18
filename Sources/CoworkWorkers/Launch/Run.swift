import CoworkConfig
import CoworkRecords
import Foundation

/// One launched worker. Settlement follows consumption of the stream and any
/// process-group stop; no producer completion can seal ahead of the follower.
actor Run: LaunchHandle, ConversationInput, TurnObserving {
  var turnObserver: (any TurnNoticing)?
  nonisolated let attachment: Attachment?
  nonisolated let id: DispatchID
  var handle: any ProcessHandle
  let settler: Settler
  let output: any OutputStoring
  let records: (any RecordStoring)?
  let notes: [String]
  let driver: (any SessionDriving)?
  let session: (any SessionDescribing)?
  let freshCapture: WorkerCapture
  var sessionTimers: SessionTimers?
  var turn = 1
  var awaitingTurn = false
  var processEnded = false
  var advancing: Task<(any ProcessHandle)?, any Error>?
  var capture: WorkerCapture
  var savedContinuation: String?
  var continuationFault: RecordStoreFailure?
  var resultFollower: Task<Void, Never>?
  var follower: Task<Void, Never>?
  var timer: Task<Void, Never>?
  var stopping: Task<Void, Never>?
  var outputFault: OutputStoreFailure?
  var stopFailed = false
  /// The one survey this run owes, kept so a second settlement path cannot
  /// scan the world again and disagree with the answer already given.
  var contained: Containment?

  init(
    id: DispatchID,
    handle: any ProcessHandle,
    settler: Settler,
    output: any OutputStoring,
    records: (any RecordStoring)? = nil,
    capture: WorkerCapture = WorkerCapture(),
    notes: [String] = [],
    driver: (any SessionDriving)? = nil,
    session: (any SessionDescribing)? = nil,
    attachment: Attachment? = nil,
  ) {
    self.attachment = attachment
    self.driver = driver
    self.session = session
    freshCapture = capture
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
    if let session {
      sessionTimers = SessionTimers(selection: session, clock: clock)
      sessionTimers?.start { [weak self] reason in await self?.expire(reason) }
    }
    followResults(clock: clock)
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

  func consume() async {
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
        await publishDenials()
        if stream == .stdout {
          await receiveResult(data)
        }
        if !(driver is any SessionResultReading),
           driver?.processPerTurn == false, capture.boundaries > 0
        {
          await reachedTurnBoundary()
        }
      case .exited, .signalled:
        if ending == nil {
          ending = await processExit(event)
        }
        timer?.cancel()
      }
    }
    await finishProcess(ending)
  }

  func processExit(_ event: ProcessEvent) async -> Ending? {
    await pollResult()
    // @use-case:workers.capture.a-detached-transcript-is-judged-when-its-worker-ends#launched
    if handle.writesItsOwnTranscript,
       let transcript = try? await output.read(.stdout, of: id).bytes
    {
      capture.read(transcript: transcript)
    }
    // @use-case:end workers.capture.a-detached-transcript-is-judged-when-its-worker-ends#launched
    let bytes = capture.finish()
    let ending = await tookItsTask(Self.ending(event).map { capture.judge($0) })
    if let ending, driver?.processPerTurn != true || ending.state != .succeeded {
      _ = await settler.reserve(ending)
    }
    for (stream, data) in bytes {
      await append(data, to: stream)
    }
    await saveContinuation()
    await publishDenials()
    return ending
  }

  /// A denial the stream reported becomes a message the caller can see without
  /// reading the transcript. It is an observation, not a settlement fact: a
  /// journal that will not take it — because the record has already ended —
  /// changes nothing about how the dispatch settles.
  func publishDenials() async {
    let denials = capture.takeDenials()
    guard !denials.isEmpty, let records else { return }
    for denial in denials {
      _ = try? await records.converse(
        id,
        .denied(tool: denial.tool, reason: denial.reason),
      )
    }
  }

  /// An exit code alone does not prove the worker ever held the task.
  ///
  /// A would-be success whose stdin task never left cowork's hands is demoted:
  /// the brief provably never reached the worker, so a caller trusting
  /// `succeeded` would be acting on a verdict about work nobody did. Only that
  /// dispatch pays — the broken pipe is one worker's, and the ending it earns
  /// is its own. An exit that already failed keeps its own reason, because that
  /// is the worker's answer and this rule is not one.
  func tookItsTask(_ proposed: Ending?) async -> Ending? {
    guard let proposed, proposed.state == .succeeded,
          await !handle.taskWasTaken() else { return proposed }
    return Ending(
      state: .failed,
      at: proposed.at,
      exitStatus: proposed.exitStatus,
      reason: "task_not_taken",
    )
  }

  func finishProcess(_ proposed: Ending?) async {
    var ending = proposed
    for (stream, bytes) in capture.finish() {
      await append(
        bytes,
        to: stream,
      )
    }
    await saveContinuation()
    await publishDenials()
    processEnded = true
    if driver?.processPerTurn == true, stopping == nil, ending?.state == .succeeded {
      if capture.continuation == nil {
        ending = Ending(state: .failed, at: Date(), reason: "session.continuation_absent")
      } else if continuationFault == nil, outputFault == nil {
        await reachedTurnBoundary()
        if continuationFault == nil {
          return
        }
      }
    }
    resultFollower?.cancel()
    sessionTimers?.cancel()
    await stopping?.value
    if let continuationFault {
      await settler.fail(.completion(continuationFault))
    } else if let ending {
      await recordEndings()
      await settler.settle(
        ending,
        outputFault: outputFault,
        containment: surveyed(),
        notes: notes,
      )
    }
  }

  /// The survivor survey, run once per ending and always after the group has
  /// been signalled — a natural exit kills the group before the ending is
  /// published, and a stop kills it before returning. `clean` is only ever what
  /// this answered.
  func surveyed() async -> Containment {
    if let contained {
      return contained
    }
    let verdict = await handle.contained(for: id)
    contained = verdict
    return verdict
  }

  /// What the pipes saw, written down before the seal closes the ledger. Only
  /// a clean end-of-file makes a channel's bytes a complete suffix, so the
  /// difference has to survive settlement.
  func recordEndings() async {
    for (stream, ending) in await handle.streamEndings() {
      do { try await output.recordEnding(ending, for: stream, of: id) } catch {
        if outputFault == nil {
          outputFault = error
        }
      }
    }
  }

  func append(_ data: Data, to stream: WorkerStream) async {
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

  func saveContinuation() async {
    guard let value = capture.continuation, value != savedContinuation, let records else { return }
    do {
      try await records.continueWith(
        value,
        for: id,
      )
      savedContinuation = value
    } catch { continuationFault = error }
  }

  static func ending(_ event: ProcessEvent) -> Ending? {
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

  func cancel() async {
    timer?.cancel()
    sessionTimers?.cancel()
    await stop(with: Ending(
      state: .cancelled,
      at: Date(),
      reason: "cancelled",
    ))
  }

  func stop(with ending: Ending) async {
    resultFollower?.cancel()
    if let stopping {
      await stopping.value
    } else {
      // Install the join before the first suspension, including reservation.
      let stopping = Task {
        do throws(SettlementFault) {
          guard try await settler.decide(ending) else { return }
          if let advancing {
            if let next = try? await advancing.value {
              install(next)
            }
          }
          if !processEnded {
            await handle.stop(gracePeriod: .seconds(2))
          }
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
    await recordEndings()
    await settler.settle(
      ending,
      outputFault: outputFault,
      containment: surveyed(),
      notes: notes,
    )
  }

  func settled() async throws(SettlementFault) -> Ending {
    // The settlement gate itself joins the consumer and signal path; a failed
    // decision write must still be answerable while the worker remains live.
    try await settler.settled()
  }
}
