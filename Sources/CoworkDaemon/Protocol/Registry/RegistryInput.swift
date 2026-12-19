import CoworkContract
import CoworkTransport

/// Checks an ask's request key and page bounds before the daemon acts on it.
enum RegistryInput {
  static func request(_ ask: SessionAsk) -> String? {
    switch ask {
    case let .status(request, _), let .list(request, _, _, _, _): request
    case let .declare(request, _, _), let .conversation(request, _, _), let .conversationStatus(
      request,
      _,
    ),
    let .showed(request, _, _), let .followUp(request, _, _): request
    case let .startCorrelated(request, _, _), let .cancelCorrelated(request, _),
         let .output(request, _, _, _, _, _), let .backends(request, _),
         let .backendModels(request, _): request
    case let .retireIfAlone(request), let .configurationStanding(request): request
    case let .noteTask(request, _, _, _, _), let .readTask(request, _), let .endTask(request, _, _),
         let .stopTask(request, _):
      request
    case .start, .cancel: nil
    }
  }

  static func valid(_ ask: SessionAsk) -> Bool {
    if let request = request(ask), request.isEmpty || request.utf8.count > 256 {
      return false
    }
    switch ask {
    case let .output(_, _, _, offset, limit, from):
      // An end page is placed by the stream's length, never by an offset.
      return (offset ?? 0) >= 0 && limit > 0 && limit <= 1024 * 1024 &&
        !(from == .end && offset != nil)
    case let .list(_, _, token, offset, limit):
      return limit > 0 && (offset == nil || token != nil) && (offset ?? 0) >= 0 &&
        !(token?.isEmpty ?? false)
    default: return true
    }
  }
}
