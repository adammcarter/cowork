/// One table in the file: `[general]`, or a family of them keyed by an id the
/// user chooses, `[cli.<id>]`.
public protocol TableDescribing: Sendable {
  var name: String { get }
  var kind: TableKind { get }
  var keys: [any KeyDescribing] { get }
  var subtables: [any TableDescribing] { get }
}

public extension TableDescribing {
  func key(_ name: String) -> (any KeyDescribing)? {
    keys.first { $0.name == name }
  }

  func subtable(_ name: String) -> (any TableDescribing)? {
    subtables.first { $0.name == name }
  }

  /// This table and every table beneath it, depth first, each with its path.
  func placed(under parent: String) -> [Placed<any TableDescribing>] {
    let path = parent.isEmpty ? name : "\(parent).\(name)"
    let here = Placed<any TableDescribing>(path: path, self)
    return [here] + subtables.flatMap { $0.placed(under: path) }
  }
}
