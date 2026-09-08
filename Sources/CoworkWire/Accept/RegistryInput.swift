/// Bounds are whole milliseconds, limited so conversion to signed nanoseconds has headroom.
enum RegistryInput {
  static let maximumMilliseconds = Int64.max / 2_000_000

  static func request(_ ask: SessionAsk) -> String? {
    switch ask {
    case let .status(request, _), let .wait(request, _, _),
         let .list(request, _, _, _, _), let .tags(request, _): request
    case let .conversation(request, _, _), let .conversationStatus(request, _),
         let .showed(request, _, _), let .followUp(request, _, _): request
    case .start, .cancel: nil
    }
  }

  static func valid(_ ask: SessionAsk) -> Bool {
    if let request = request(ask), request.isEmpty || request.utf8.count > 256 {
      return false
    }
    switch ask {
    case let .wait(_, _, milliseconds):
      return milliseconds >= 0 && milliseconds <= maximumMilliseconds
    case let .list(_, _, token, offset, limit):
      return limit > 0 && (offset == nil || token != nil) && (offset ?? 0) >= 0 &&
        !(token?.isEmpty ?? false)
    default: return true
    }
  }
}
