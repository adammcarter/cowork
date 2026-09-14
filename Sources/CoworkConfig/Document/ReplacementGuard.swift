/// Refuses text holding a Unicode replacement character, before the parser
/// sees it.
///
/// Found by the fuzz suite: one corrupted byte in a valid file decodes to
/// U+FFFD, and `schema\u{FFFD}= 1` reaches a point inside the TOML library
/// where its UTF-8 decoder is fed another byte after it has already flagged an
/// error. The library asserts that cannot happen. With assertions compiled in
/// the process traps; with them compiled out the same assertion becomes an
/// optimiser assumption, which is worse — the answer is then undefined rather
/// than wrong. Neither is a refusal, so the file is refused here instead.
///
/// U+FFFD is never something a person typed. It is what a decoder leaves
/// behind when the bytes were not valid UTF-8, so its presence already means
/// the file is damaged, and saying so is more use than a parse error pointing
/// at a column.
enum ReplacementGuard {
  static let replacement: Character = "\u{FFFD}"

  static func check(_ text: String) throws(Malformed) {
    guard let offset = text.firstIndex(of: replacement) else { return }
    let line = text[text.startIndex ..< offset].lazy.filter { $0 == "\n" }.count + 1
    throw .notTOML(
      "line \(line) holds a Unicode replacement character, so this file was not "
        + "valid UTF-8 when it was written",
    )
  }
}
