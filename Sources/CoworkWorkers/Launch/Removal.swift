/// What one conditional unlink observed: anything it could not prove it owned,
/// and whether the file cowork created was already gone from that name.
///
/// `alreadyAbsent` is not the same claim as a removal. A replacement, a foreign
/// inode and an empty name all mean the same thing about cowork's own file —
/// it is not there — and none of them is an unlink cowork performed.
struct Removal: Equatable, Sendable {
  var notes: [String] = []
  var alreadyAbsent = false

  static let unlinked = Removal()
  static let absent = Removal(alreadyAbsent: true)

  static func retained(_ note: String) -> Removal {
    Removal(notes: [note], alreadyAbsent: true)
  }

  func naming(_ path: String) -> Removal {
    Removal(notes: notes.map { "\($0): \(path)" }, alreadyAbsent: alreadyAbsent)
  }
}
