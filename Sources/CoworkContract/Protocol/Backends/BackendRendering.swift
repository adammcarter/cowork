import Foundation

/// HOW A CONFIGURED STRING IS SHOWN TO SOMEBODY.
///
/// A backend name and an endpoint host come out of a file cowork does not
/// control, and they are read in a terminal that obeys whatever is in them. A
/// bidi override inside a name reorders the line around it, so a row can be made
/// to read as another row; a control scalar can erase what was printed before
/// it. Neither is a hypothetical: they are what a hostile value is FOR.
///
/// So every configured value that travels gets three things, in this order:
///
/// 1. **Escaped** — backslash first, then every control and format scalar as a
///    visible `\u{XXXX}`. Backslash first is what makes the rendering reversible:
///    a rendered field decodes to exactly one source text, and `\u{202E}` in a
///    file is not confusable with the override itself.
/// 2. **Bounded** — cut at a ceiling, with the row saying it was cut. A value
///    quietly truncated is a value a caller may act on the wrong half of.
/// 3. **Framed** — wrapped in one renderer-owned isolate pair, so ordinary
///    right-to-left text still displays as itself. Escaping real Arabic or
///    Hebrew would make the tool worse than the attack it was defending against.
enum BackendRendering {
  /// The most of one value anybody needs to see. Long enough for any real path
  /// or host, short enough that a row cannot be used as a payload carrier.
  static let valueCeiling = 512
  /// The most one encoded row may weigh. What makes any budget in front of it a
  /// budget rather than a hope.
  static let rowCeiling = 16 * 1024

  static let isolateStart = "\u{2066}"
  static let isolateEnd = "\u{2069}"

  /// The rendered form of `text`, and whether it had to be cut to fit.
  static func display(_ text: String) -> (value: String, truncated: Bool) {
    var escaped = ""
    var truncated = false
    for scalar in text.unicodeScalars {
      let piece = if scalar == "\\" {
        "\\\\"
      } else if needsEscaping(scalar) {
        String(format: "\\u{%04X}", scalar.value)
      } else {
        String(scalar)
      }
      guard escaped.count + piece.count <= valueCeiling else {
        truncated = true
        break
      }
      escaped += piece
    }
    return (isolateStart + escaped + isolateEnd, truncated)
  }

  /// Controls and the scalars that reorder or hide what is around them. General
  /// category Cf is the whole bidi family — overrides, embeddings, isolates and
  /// the marks — plus the invisible formatting scalars that go with them.
  private static func needsEscaping(_ scalar: Unicode.Scalar) -> Bool {
    if scalar.value < 0x20 || (0x7F ... 0x9F).contains(scalar.value) {
      return true
    }
    return scalar.properties.generalCategory == .format
  }
}
