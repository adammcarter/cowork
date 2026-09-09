import CoworkRecords
import Foundation

/// Nil means unrestricted. An empty string is an exact empty value.
public struct LedgerFilter: Codable, Sendable {
  public let id: DispatchID?
  public let state: DispatchState?
  public let backend: String?
  public let session: String?
  public let tag: String?
  public let task: String?
  public let workspace: LedgerWorkspace?

  public init(
    id: DispatchID? = nil,
    state: DispatchState? = nil,
    backend: String? = nil,
    session: String? = nil,
    tag: String? = nil,
    task: String? = nil,
    workspace: LedgerWorkspace? = nil,
  ) {
    self.id = id
    self.state = state
    self.backend = backend
    self.session = session
    self.tag = tag
    self.task = task
    self.workspace = workspace
  }

  func matches(_ record: Record) -> Bool {
    membership(record) != .excluded
  }

  public func membership(_ record: Record) -> LedgerMembership {
    if let id, record.id != id {
      return .excluded
    }
    if let state, record.state != state {
      return .excluded
    }
    if let backend, !record.backend.utf8.elementsEqual(backend.utf8) {
      return .excluded
    }
    if let session, !record.origin.session.utf8.elementsEqual(session.utf8) {
      return .excluded
    }
    if let tag, !(record.tags ?? []).contains(where: { $0.utf8.elementsEqual(tag.utf8) }) {
      return .excluded
    }
    return contentMembership(record)
  }

  private func contentMembership(_ record: Record) -> LedgerMembership {
    var unknown: [String] = []
    if let task {
      if let stored = record.task {
        if !Self.fold(stored).contains(Self.fold(task)) {
          return .excluded
        }
      } else {
        unknown.append("task")
      }
    }
    if let workspace {
      if let facts = record.launchFacts {
        switch workspace {
        case .none:
          if facts.workspace != nil {
            return .excluded
          }
        case let .exact(path):
          guard let stored = facts.workspace,
                stored.utf8.elementsEqual(path.utf8) else { return .excluded }
        }
      } else {
        unknown.append("workspace")
      }
    }
    return unknown.isEmpty ? .confirmed : .unknown(unknown)
  }

  public var unknownFieldsForDamagedRecord: [String] {
    [
      ("state", state != nil),
      ("backend", backend != nil),
      ("task", task != nil),
      ("workspace", workspace != nil),
      ("tag", tag != nil),
      ("scope", session != nil),
    ]
    .filter(\.1).map(\.0)
  }

  private static func fold(_ value: String) -> String {
    var folded = String.UnicodeScalarView()
    for scalar in value.decomposedStringWithCanonicalMapping.unicodeScalars {
      if let mapping = CaseFolding
        .folded(scalar)
      {
        folded.append(contentsOf: mapping.unicodeScalars)
      } else {
        folded.append(scalar)
      }
    }
    return String(folded).decomposedStringWithCanonicalMapping
  }
}
