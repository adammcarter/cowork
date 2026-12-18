import CoworkToolKit

// @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#admission
/// The requests a session holds open, and the limits on them the hand-rolled
/// server enforces: an id the session can name, no id twice while it is
/// pending, at most `ceiling` pending at once, and a batch of a bounded size.
///
/// The SDK refuses a duplicate id itself but holds no ceiling and accepts any
/// id it can decode, so these stay ours.
struct RequestAdmission {
  enum Verdict: Equatable {
    case admitted
    case refused(JSON)
  }

  static let ceiling = 1024

  private var pending: Set<RPCID> = []

  var pendingCount: Int {
    pending.count
  }

  mutating func admit(_ message: JSON) -> Verdict {
    if let items = message.array {
      return admit(batch: items)
    }
    release(cancelledBy: message)
    guard Self.isRequest(message), let raw = message.object?["id"] else { return .admitted }
    guard let id = RPCID(raw) else {
      return .refused(RPCReply.error(-32600, "Invalid request id"))
    }
    guard !pending.contains(id), pending.count < Self.ceiling else {
      return .refused(
        RPCReply.error(-32600, "Duplicate id or too many pending requests", id: id.json),
      )
    }
    pending.insert(id)
    return .admitted
  }

  /// An answer leaving the session closes the request it answers.
  mutating func answered(_ message: JSON) {
    for item in message.array ?? [message] where item.object?["method"] == nil {
      if let id = RPCID(item["id"]) {
        pending.remove(id)
      }
    }
  }

  private mutating func admit(batch items: [JSON]) -> Verdict {
    guard !items.isEmpty, items.count <= Self.ceiling else {
      return .refused(RPCReply.error(-32600, "Invalid batch size"))
    }
    let ids = items.filter(Self.isRequest).compactMap { RPCID($0["id"]) }
    guard pending.count + ids.count <= Self.ceiling else {
      return .refused(RPCReply.error(-32600, "Duplicate id or too many pending requests"))
    }
    for item in items {
      release(cancelledBy: item)
    }
    pending.formUnion(ids)
    return .admitted
  }

  private mutating func release(cancelledBy message: JSON) {
    guard message["method"].string == "notifications/cancelled",
          let id = RPCID(message["params"]["requestId"]) else { return }
    pending.remove(id)
  }

  private static func isRequest(_ message: JSON) -> Bool {
    guard let object = message.object else { return false }
    return object["method"] != nil && object["id"] != nil
  }
}

// @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#admission
