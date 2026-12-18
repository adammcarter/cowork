/// The ONE escape grammar every echoed scalar passes through, and the reason it
/// is a property set rather than a list.
///
/// A hand-written repertoire misses U+2028, the Hangul fillers and the tag
/// characters, so the profile is stated as the classification the toolchain
/// already owns — `Cc`, `Cf`, `Zl`, `Zp`, `Default_Ignorable_Code_Point`,
/// noncharacters — plus the literal backslash. Everything else passes through
/// byte-identical, because escaping ordinary text would make every non-ASCII
/// task unreadable and the rendering worse than the attack.
///
/// The backslash is what keeps the grammar INJECTIVE. Without it a caller can
/// write the six characters `\u{1B}` and have them render identically to a real
/// ESC, and a reader can no longer tell a rendering from the text it renders.
public enum HostileScalars {
  /// Whether this scalar may not travel as itself.
  public static func requiresEscape(_ scalar: Unicode.Scalar) -> Bool {
    if scalar == "\\" {
      return true
    }
    let properties = scalar.properties
    if properties.isDefaultIgnorableCodePoint || properties.isNoncharacterCodePoint {
      return true
    }
    return switch properties.generalCategory {
    case .control, .format, .lineSeparator, .paragraphSeparator: true
    default: false
    }
  }

  /// The two layout scalars a field read inside a JSON string keeps as
  /// itself: a line feed and a tab. JSON encodes them as `\n` and `\t`, so
  /// they cannot end the string, start a line of the document or move a
  /// cursor, and a model reading an answer reads its real lines. A carriage
  /// return is not layout here: a terminal uses it to overwrite a line, so it
  /// stays a token like every other control.
  public static let layout: Set<Unicode.Scalar> = ["\n", "\t"]

  /// Whether this scalar may not travel as itself where `keepingLayout` lets
  /// a line feed and a tab through. Still injective: a backslash is a token, so
  /// a caller cannot spell a real line feed's rendering.
  public static func requiresEscape(_ scalar: Unicode.Scalar, keepingLayout: Bool) -> Bool {
    guard keepingLayout, layout.contains(scalar) else { return requiresEscape(scalar) }
    return false
  }

  /// The canonical token: `\\` for a backslash, otherwise `\u{HEX}` — uppercase,
  /// no leading zeroes, no alternate spelling anywhere in the package.
  public static func token(_ scalar: Unicode.Scalar) -> String {
    scalar == "\\" ? #"\\"#
      : #"\u{"# + String(scalar.value, radix: 16, uppercase: true) + "}"
  }

  /// What ONE scalar costs on the wire once rendered — a whole token, or its own
  /// UTF-8 bytes. Measured rather than rendered, so a budget walk builds no
  /// string it will throw away.
  public static func width(of scalar: Unicode.Scalar, keepingLayout: Bool = false) -> Int {
    if requiresEscape(scalar, keepingLayout: keepingLayout) {
      return token(scalar).utf8.count
    }
    return switch scalar.value {
    case ..<0x80: 1
    case ..<0x800: 2
    case ..<0x10000: 3
    default: 4
    }
  }

  /// What one whole `Character` costs, which is the sum of its scalars' — and
  /// the number a grapheme walk has to look at BEFORE it appends anything,
  /// because one grapheme can carry ten thousand combining marks and is
  /// therefore not a bounded unit.
  public static func width(of character: Character, keepingLayout: Bool = false) -> Int {
    character.unicodeScalars.reduce(0) { $0 + width(of: $1, keepingLayout: keepingLayout) }
  }

  /// The whole text rendered, with no bound and no bidi frame.
  ///
  /// Unbounded because the surfaces that reach for this one read a single value
  /// on purpose; unframed because a frame would land inside a value a caller
  /// copies back out. Clean text comes back byte-identical.
  public static func escaping(_ text: String) -> String {
    var rendered = String.UnicodeScalarView()
    for scalar in text.unicodeScalars {
      if requiresEscape(scalar) {
        rendered.append(contentsOf: token(scalar).unicodeScalars)
      } else {
        rendered.append(scalar)
      }
    }
    return String(rendered)
  }

  /// The largest one token can be: `\u{10FFFF}`, ten bytes. A budget below this
  /// could not promise progress, so every budget is checked against it.
  public static let largestTokenBytes = 10

  /// The renderer's own first-strong isolate — U+2068, and cowork's alone,
  /// because a caller's copy was escaped in the pass before this one.
  public static let isolateOpen: Unicode.Scalar = "\u{2068}"
  /// The matching pop, U+2069.
  public static let isolateClose: Unicode.Scalar = "\u{2069}"
}
