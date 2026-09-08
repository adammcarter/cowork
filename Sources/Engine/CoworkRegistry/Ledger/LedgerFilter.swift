import CoworkRecords

/// Nil means unrestricted. An empty string is an exact empty value.
public struct LedgerFilter: Codable, Sendable {
  public let id: DispatchID?
  public let state: DispatchState?
  public let backend: String?
  public let session: String?
  public let tag: String?

  public init(
    id: DispatchID? = nil,
    state: DispatchState? = nil,
    backend: String? = nil,
    session: String? = nil,
    tag: String? = nil,
  ) {
    self.id = id
    self.state = state
    self.backend = backend
    self.session = session
    self.tag = tag
  }

  func matches(_ record: Record) -> Bool {
    if let id, record.id != id {
      return false
    }
    if let state, record.state != state {
      return false
    }
    if let backend, !record.backend.utf8.elementsEqual(backend.utf8) {
      return false
    }
    if let session, !record.origin.session.utf8.elementsEqual(session.utf8) {
      return false
    }
    if let tag, !(record.tags ?? []).contains(where: { $0.utf8.elementsEqual(tag.utf8) }) {
      return false
    }
    return true
  }
}
