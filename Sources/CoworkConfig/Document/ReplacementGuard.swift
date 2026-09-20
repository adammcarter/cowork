/// Refuses text holding a Unicode replacement character, before the parser
/// sees it.
///
/// What was observed: the fuzz suite, built by Xcode, died with SIGTRAP inside
/// the TOML library's whitespace scanning, and the input captured at the crash
/// was the smallest valid file with one byte corrupted — `schema\u{FFFD}= 1`.
/// The library's assertion macro compiles to `assert` where `NDEBUG` is unset
/// and to `__builtin_assume` where it is set, which is why the same input
/// traps under one build and not the other; an assumption on a premise that
/// does not hold is worse than the trap, because the answer is then undefined
/// rather than merely wrong.
///
/// What was NOT established: which assertion fired. The decoder carries one
/// that a byte is never fed after an error has been flagged, and that is the
/// likeliest candidate from the stack, but the frame was inlined and nobody
/// has proved it. The refusal here does not depend on knowing: cowork will not
/// hand a damaged file to a parser that has been seen to trap on one.
///
/// U+FFFD is never something a person typed. It is what a decoder leaves
/// behind when the bytes were not valid UTF-8, so its presence already means
/// the file is damaged, and saying so is more use than a parse error pointing
/// at a column.
///
/// This guard stands in front of nearly every randomly generated input, since
/// random bytes are almost never valid UTF-8. The fuzz suite keeps a case that
/// generates VALID text on purpose, so the parser is still fuzzed rather than
/// only this guard.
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
