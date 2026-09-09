import CoworkRecords
import Foundation

extension Run {
  func noticeTurns(with observer: any TurnNoticing) async {
    turnObserver = observer
    if let record = try? await records?.read(id), record.ending == nil,
       let journal = record.conversation, journal.phase == .awaiting
    {
      await observer.awaitingInput(id, turn: journal.turn)
    }
  }

  func expire(_ reason: String) async {
    guard !Task.isCancelled else { return }
    await stop(with: Ending(state: .timedOut, at: Date(), reason: reason))
  }

  func reachedTurnBoundary() async {
    guard driver != nil, !awaitingTurn, stopping == nil else { return }
    awaitingTurn = true
    if driver?.processPerTurn == false {
      await append(capture.turnOutput(), to: .stdout)
    }
    await saveContinuation()
    if continuationFault != nil || outputFault != nil {
      stopAfterBoundaryFailure()
      return
    }
    sessionTimers?.awaiting { [weak self] reason in await self?.expire(reason) }
    do {
      _ = try await records?.converse(id, .awaitTurn(turn))
      await turnObserver?.awaitingInput(id, turn: turn)
    } catch {
      continuationFault = .unwritable(id, "session.turn_boundary: \(error)")
      stopAfterBoundaryFailure()
    }
  }

  func stopAfterBoundaryFailure() {
    guard driver?.processPerTurn == false else { return }
    Task { await self.stop(with: Ending(
      state: .cancelled, at: Date(), reason: "session.persistence_failed",
    )) }
  }

  func send(_ frame: ConversationFrame) async throws(InputFailure) {
    guard let driver else {
      guard let input = handle as? any ConversationInput else { throw .closed }
      try await input.send(frame)
      return
    }
    guard stopping == nil, awaitingTurn, frame.turn == turn + 1, advancing == nil else {
      throw .closed
    }
    _ = try frame.bytes()
    awaitingTurn = false
    let continuation = capture.continuation
    let current = handle
    // Join the old consumer before publishing a new follower; an idle per-turn driver
    // has no process left to signal, but its capture must already be drained.
    if driver.processPerTurn {
      await follower?.value
    }
    if driver.processPerTurn {
      capture.beginProcess(using: freshCapture)
    } else {
      capture.beginTurn()
    }
    turn = frame.turn
    sessionTimers?.running { [weak self] reason in await self?.expire(reason) }
    let pending = Task { try await driver.advance(
      frame,
      continuation: continuation,
      current: current,
    ) }
    advancing = pending
    do {
      let next = try await pending.value
      advancing = nil
      if let next {
        install(next)
      }
      if stopping != nil {
        await next?.stop(gracePeriod: .zero)
        throw InputFailure.closed
      }
    } catch {
      advancing = nil
      Task { await self.stop(with: Ending(
        state: .cancelled,
        at: Date(),
        reason: "session.input_failed",
      )) }
      throw .failed
    }
  }

  func install(_ next: any ProcessHandle) {
    guard processEnded || handle.pid != next.pid else { return }
    handle = next
    processEnded = false
    follower = Task { await consume() }
  }

  func closeInput() async {
    sessionTimers?.phase?.cancel()
    if let driver {
      await driver.close(handle)
      if driver.processPerTurn, processEnded {
        sessionTimers?.cancel()
        await settler.settle(
          Ending(state: .succeeded, at: Date()),
          outputFault: outputFault,
          containment: surveyed(),
          notes: notes,
        )
      }
    } else {
      await (handle as? any ConversationInput)?.closeInput()
    }
  }

  func sessionDetached() async {
    sessionTimers?.cancel()
    await stop(with: Ending(state: .cancelled, at: Date(), reason: "session detached"))
  }
}
