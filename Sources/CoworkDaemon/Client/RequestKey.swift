import CoworkContract

enum RequestKey {
  static func of(_ ask: SessionAsk) -> String? {
    switch ask {
    case let .declare(request, _, _): request
    case let .status(request, _), let .list(request, _, _, _, _),
         let .conversation(request, _, _), let .conversationStatus(request, _),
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
}
