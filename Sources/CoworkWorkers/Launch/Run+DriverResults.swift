import CoworkContract
import CoworkRecords
import Foundation

extension Run {
  func followResults(clock: any Clock<Duration>) {
    guard let source = driver as? any SessionResultReading, source.pollsResults else { return }
    resultFollower = Task { [weak self] in
      while !Task.isCancelled {
        await self?.pollResult()
        do { try await clock.sleep(for: .milliseconds(25)) } catch { return }
      }
    }
  }

  func pollResult() async {
    guard let source = driver as? any SessionResultReading, source.pollsResults else { return }
    do {
      if let result = try await source.poll(turn: turn) {
        await accept(result)
      }
    } catch { driverFailed(error) }
  }

  func receiveResult(_ bytes: Data) async {
    guard let source = driver as? any SessionResultReading else { return }
    do {
      if let result = try await source.receive(bytes, current: handle) {
        await accept(result)
      }
    } catch { driverFailed(error) }
  }

  func accept(_ result: SessionTurnResult) async {
    guard result.turn == turn, !awaitingTurn, stopping == nil else { return }
    capture.declare(result)
    if result.succeeded {
      await reachedTurnBoundary()
    } else {
      let ending = capture.judge(Ending(state: .succeeded, at: Date()))
      Task { await self.stop(with: ending) }
    }
  }

  func driverFailed(_ error: any Error) {
    let reason = Self.failedReason(error)
    Task { await self.stop(with: Ending(state: .failed, at: Date(), reason: reason)) }
  }

  /// The reason a driver's failure ends the dispatch on: the driver's own word,
  /// or one fixed word for anything else, never the error's text.
  static func failedReason(_ error: any Error) -> String {
    (error as? SessionDriverFailure)?.rawValue ?? "session.protocol_failure"
  }
}
