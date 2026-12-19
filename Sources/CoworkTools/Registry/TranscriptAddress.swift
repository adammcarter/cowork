import CoworkContract

struct TranscriptAddress {
  let id: DispatchID
  let stream: WorkerStream

  init?(_ uri: String) {
    guard let parts = Self.parts(of: uri), let id = DispatchID(parts.name) else { return nil }
    self.init(id: id, stream: parts.stream)
  }

  init(id: DispatchID, stream: WorkerStream) {
    self.id = id
    self.stream = stream
  }

  /// The two segments of a transcript address: the name it gives the
  /// dispatch, unread, and the stream.
  static func parts(of uri: String) -> (name: String, stream: WorkerStream)? {
    let prefix = "cowork://dispatch/"
    guard uri.hasPrefix(prefix) else { return nil }
    let parts = uri.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count == 2,
          let stream = WorkerStream(rawValue: String(parts[1])) else { return nil }
    return (String(parts[0]), stream)
  }
}
