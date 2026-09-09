import CoworkRecords

struct TranscriptAddress {
  let id: DispatchID
  let stream: WorkerStream

  init?(_ uri: String) {
    let prefix = "cowork://dispatch/"
    guard uri.hasPrefix(prefix) else { return nil }
    let parts = uri.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count == 2, let id = DispatchID(String(parts[0])),
          let stream = WorkerStream(rawValue: String(parts[1])) else { return nil }
    self.id = id
    self.stream = stream
  }
}
