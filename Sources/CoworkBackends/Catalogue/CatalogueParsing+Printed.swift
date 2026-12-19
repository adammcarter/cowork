import CoworkContract

// @use-case:backends.catalogue.a-printed-listing-names-the-models-it-lists#printed
/// A printed listing read as the one format cowork knows for it: one model a
/// line, the id first, optionally after a `*` or `-` bullet, then nothing,
/// a ` - ` description or a parenthesised note; `(default)` names the
/// default. Any other line is a heading or prose and stays in the transcript
/// only, so an id is read off a line, never guessed from one.
extension CatalogueParsing {
  static func printed(_ lines: [String], backend: String) -> BackendCatalogue {
    var models: [CatalogueModel] = []
    var seen: Set<String> = []
    var fallback: String?
    for line in lines {
      guard let entry = entry(line) else { continue }
      if seen.insert(entry.id).inserted {
        models.append(CatalogueModel(id: entry.id))
      }
      if fallback == nil, entry.isDefault {
        fallback = entry.id
      }
    }
    return BackendCatalogue(
      backend: backend,
      models: models,
      transcript: lines,
      defaultModel: fallback,
    )
  }

  private static func entry(_ line: String) -> (id: String, isDefault: Bool)? {
    var rest = Substring(line).drop { $0.isWhitespace }
    for bullet in ["* ", "- "] where rest.hasPrefix(bullet) {
      rest = rest.dropFirst(bullet.count).drop { $0.isWhitespace }
    }
    let id = rest.prefix { !$0.isWhitespace }
    let tail = rest.dropFirst(id.count).drop { $0.isWhitespace }
    guard !id.isEmpty, id.last != ":", id.contains(where: { $0.isLetter || $0.isNumber }),
          tail.isEmpty || tail.hasPrefix("- ") || tail == "-" || tail.hasPrefix("(")
    else { return nil }
    return (String(id), tail.lowercased().contains("(default)"))
  }
}

// @use-case:end backends.catalogue.a-printed-listing-names-the-models-it-lists#printed
