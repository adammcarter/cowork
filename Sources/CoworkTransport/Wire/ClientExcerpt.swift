/// Refusals echo a bounded UTF-8 excerpt, including its visible truncation marker.
package enum ClientExcerpt {
  package static func of(_ value: String) -> String {
    let ceiling = 256
    guard value.utf8.count > ceiling else { return value }
    let marker = "…[truncated]"
    var remaining = ceiling - marker.utf8.count
    var excerpt = String.UnicodeScalarView()
    for scalar in value.unicodeScalars {
      let bytes = scalar.utf8.count
      guard bytes <= remaining else { break }
      excerpt.append(scalar)
      remaining -= bytes
    }
    return String(excerpt) + marker
  }
}
