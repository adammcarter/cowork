extension ConfigValue {
  /// The strings of an array of strings; nil for anything else.
  var strings: [String]? {
    guard let items = array else { return nil }
    let values = items.compactMap(\.string)
    return values.count == items.count ? values : nil
  }

  /// The entries of a table of strings; nil for anything else.
  var stringTable: [String: String]? {
    guard let entries = table else { return nil }
    let values = entries.compactMapValues(\.string)
    return values.count == entries.count ? values : nil
  }
}
