import CoworkFailures

package enum Excerpt {
  /// The echo ceiling, in bytes of the RENDERED text.
  ///
  /// Spent on escaped tokens rather than on the raw value, because escaping
  /// inflates: 2048 ESC characters are 2048 raw bytes and 12,288 rendered ones,
  /// so a raw-byte cap in front of an escape pass is not a cap at all.
  package static let ceiling = 256

  /// One untrusted echoed string, rendered through the one grammar and bounded
  /// in whole tokens. Clean text under the ceiling comes back byte-identical.
  ///
  /// No frame here: this is the ordinary echo, and a bidi frame belongs to the
  /// `-display` keys a `RenderedField` owns.
  package static func of(_ text: String) -> String {
    let marker = "…[truncated]"
    let width = text.unicodeScalars.reduce(0) { $0 + HostileScalars.width(of: $1) }
    guard width > ceiling else { return HostileScalars.escaping(text) }
    // The marker counts INSIDE the ceiling. A token is indivisible, so what the
    // walk leaves can never end in a dangling `\` or an unclosed `\u{`.
    return String(rendered(text, within: ceiling - marker.utf8.count)) + marker
  }

  /// Every string in an answer, rendered exactly once.
  ///
  /// `.display` is the one case that passes through: a `RenderedField` has
  /// already escaped, bounded and framed it, and rendering it again would turn
  /// the renderer's own isolate into `\u{2068}`.
  package static func bound(_ value: JSON) -> JSON {
    switch value {
    case let .display(text): .string(text)
    case let .string(text): .string(of(text))
    case let .array(items): .array(items.map(bound))
    case let .object(fields): .object(fields.mapValues(bound))
    default: value
    }
  }

  /// The keys an answer declares exact, carried whole.
  ///
  /// These are cowork's OWN text — a shell command it shell-quoted itself, a
  /// tool call it composed — and a caller runs them or parses them. Rendering
  /// one would corrupt it: an executable path holding a single quote is quoted
  /// as `'\''`, and doubling that backslash breaks the command the field exists
  /// to hand over. So the grammar stops here on purpose, and what passes is
  /// bounded by cowork having built it rather than by a budget.
  ///
  /// A value a `RenderedField` produced is the exception and passes rendered:
  /// it was a caller's, and it was rendered exactly once on the way in.
  package static func exact(_ value: JSON) -> JSON {
    switch value {
    case let .display(text): .string(text)
    case let .array(items): .array(items.map(exact))
    case let .object(fields): .object(fields.mapValues(exact))
    default: value
    }
  }

  private static func rendered(_ text: String, within budget: Int) -> String.UnicodeScalarView {
    var room = budget
    var result = String.UnicodeScalarView()
    for scalar in text.unicodeScalars {
      let width = HostileScalars.width(of: scalar)
      guard width <= room else { break }
      if HostileScalars.requiresEscape(scalar) {
        result.append(contentsOf: HostileScalars.token(scalar).unicodeScalars)
      } else {
        result.append(scalar)
      }
      room -= width
    }
    return result
  }
}
