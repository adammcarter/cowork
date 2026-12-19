import Foundation

public extension LaunchRequest {
  func validateTags() throws(RequestRefusal) {
    var seen: [String] = []
    for tag in tags ?? [] {
      guard tag.utf8.count <= 80 else { throw .tagTooLong }
      guard !tag.contains("\u{0}"),
            !tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else {
        throw .blankTag
      }
      guard !seen.contains(where: { $0.utf8.elementsEqual(tag.utf8) }) else {
        throw .duplicateTag
      }
      seen.append(tag)
    }
  }
}
