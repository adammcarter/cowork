import CoworkContract
import CoworkFailures
import CoworkMCP
import CoworkToolKit

extension ToolSession {
  // @use-case:tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#refused-introduction
  /// Attaches the session. A daemon that will not take it is said as
  /// daemon.introduction_failed, its greeting written once on the session's
  /// own stderr and never sent to the client.
  func introduce() async throws {
    do {
      let greeting = try await daemon.attach(hello)
      guard case .serving = greeting else {
        throw SessionFailure.introductionFailed(greeting.plainWords)
      }
    } catch {
      let failure = Self.failedIntroduction(error)
      await writeDown(failure)
      throw failure
    }
  }

  // @use-case:end tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#refused-introduction

  func close() async {
    await daemon.close()
  }

  /// `error` as the introduction's own failure, its detail what the daemon
  /// said or what the attach met.
  private static func failedIntroduction(_ error: any Error) -> SessionFailure {
    if let failure = error as? SessionFailure, case .introductionFailed = failure {
      return failure
    }
    if let refusal = error as? GreetingRefusal {
      return .introductionFailed(refusal.greeting.plainWords)
    }
    let named = UnwordedFailure.naming(error)
    return .introductionFailed(named.detail ?? named.word.text)
  }
}
