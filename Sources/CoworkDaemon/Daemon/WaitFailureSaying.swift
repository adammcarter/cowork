import CoworkFailures
import CoworkRecords
import CoworkRegistry

// @use-case:registry.cross-process.a-failure-crosses-as-a-word-and-an-id#wait
/// The registry's answers, with a wait that failed said as its word: the
/// record store's or the settlement's text is written to the daemon's stderr
/// and never crosses.
struct WaitFailureSaying: RegistryAnswering, FailureSaying {
  let inner: any RegistryAnswering
  let failures: any FailureReporting

  func close() async {
    await inner.close()
  }

  func answer(_ ask: SessionAsk) async -> SessionAnswer? {
    guard let answer = await inner.answer(ask) else { return nil }
    let waited: DispatchID? = if case let .wait(_, id, _) = ask {
      DispatchID(id)
    } else {
      nil
    }
    switch answer.result {
    case let .waited(.recordUnreadable(failure)):
      return await SessionAnswer(request: answer.request, result: say(failure, about: waited))
    case let .waited(.settlementFault(fault)):
      return await SessionAnswer(request: answer.request, result: say(fault, about: waited))
    default:
      return answer
    }
  }
}

// @use-case:end registry.cross-process.a-failure-crosses-as-a-word-and-an-id#wait
