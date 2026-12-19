/// Refuses text nested deeper than any configuration could be, before the
/// parser sees it.
///
/// Measured while writing the stress suite: a key with a thousand dotted
/// segments overflowed the stack inside the TOML library and took the process
/// down with SIGBUS, well before the library's own 128-level ceiling could be
/// checked. Nothing in a configuration nests past four levels, so a file that
/// nests past sixty-four is refused here by name, in one pass over the text,
/// with no recursion anywhere.
enum NestingGuard {
  static let ceiling = 64

  /// The deepest nesting the text asks for: dotted segments in a key or table
  /// header, plus inline-table and array brackets open at any point.
  static func depth(of text: String) -> Int {
    var scan = Scan()
    for character in text {
      scan.step(character)
    }
    return scan.deepest
  }

  /// One pass over the text, one character at a time. Strings and comments are
  /// skipped; brackets and dots outside them are the depth.
  private struct Scan {
    var deepest = 0
    private var brackets = 0
    private var dots = 0
    private var inString: Character?
    private var inComment = false
    private var escaped = false

    mutating func step(_ character: Character) {
      if inComment {
        if character == "\n" {
          inComment = false
          dots = 0
        }
      } else if let quote = inString {
        // Literal TOML strings have no escapes. Basic strings escape one
        // character at a time, so an even backslash run cannot hide a quote.
        if quote == "\"", !escaped, character == "\\" {
          escaped = true
        } else {
          if character == quote, !escaped {
            inString = nil
          }
          escaped = false
        }
      } else {
        stepOutsideStrings(character)
        deepest = max(deepest, brackets + dots)
      }
    }

    private mutating func stepOutsideStrings(_ character: Character) {
      switch character {
      case "\"", "'": inString = character
      case "#": inComment = true
      case "{", "[": brackets += 1
      case "}", "]": brackets = max(0, brackets - 1)
      case ".": dots += 1
      case "\n", "=", ",": dots = 0
      default: break
      }
    }
  }

  static func check(_ text: String) throws(Malformed) {
    let depth = depth(of: text)
    if depth > ceiling {
      throw .notTOML("nested \(depth) levels deep; cowork reads no more than \(ceiling)")
    }
  }
}
