import CoworkFailures

/// One caller-supplied value rendered EXACTLY ONCE into the visible escape
/// grammar and wrapped in the renderer's own bidi frame.
///
/// The whole of the double-rendering defence, and it is structural rather than
/// remembered: raw record text goes in through the one initialiser, the framed
/// wire text leaves only as `display`, and `Excerpt` recognises that case and
/// passes it through untouched. A value that CANNOT reach the renderer twice
/// never renders twice.
///
/// The order is a rule, not a preference:
///
/// 1. **Escape, per Unicode scalar**, through `HostileScalars` — the property
///    set, so a scalar nobody thought of is caught by classification.
/// 2. **Bound the ESCAPED text, in whole tokens.** Escaping inflates: 2048 ESC
///    characters render as 12,288 bytes, so bounding the raw text and escaping
///    afterwards would reopen the oversized-field dead end through the escape
///    path. One indivisible token is appended only when ALL of it fits, so a
///    partial `\u{1` is impossible rather than merely unlikely — there is no
///    post-render cut anywhere.
/// 3. **Frame, after escaping.** Plain Hebrew or Arabic reorders neighbouring
///    ASCII through the bidi algorithm itself, no control character required, so
///    escaping controls was never enough. The frame is cowork's own FSI…PDI; a
///    caller's copy was escaped in step 1, so the only active isolates on the
///    wire belong to the renderer. The frame sits OUTSIDE the content budget.
public struct RenderedField: Equatable, Sendable {
  /// Which bound stopped the walk, said out loud: a caller handed 280 whole
  /// characters and one that ran out of bytes inside a single grapheme are in
  /// different situations, and only one of them can ask for more of the same.
  public enum Bound: String, Equatable, Sendable {
    /// Nothing was left out.
    case none
    /// The character cap stopped it — the ordinary case for ordinary text.
    case characters
    /// The byte budget stopped it.
    case bytes
  }

  /// What one walk left behind: the rendered content and the three facts about
  /// where it stopped. Its own type rather than a tuple, so a caller reads the
  /// counts by name instead of by position.
  private struct Walk {
    let content: String.UnicodeScalarView
    let characters: Int
    let scalars: Int
    let bound: Bound

    init(_ content: String.UnicodeScalarView, characters: Int, scalars: Int, bound: Bound) {
      self.content = content
      self.characters = characters
      self.scalars = scalars
      self.bound = bound
    }
  }

  private let wire: String
  /// The escaped, bounded content, without the frame.
  private let content: String
  /// Whole `Character`s in the RAW value.
  public let rawCharacters: Int
  /// Unicode scalars in the RAW value — the unit truncation is judged in.
  public let rawScalars: Int
  /// UTF-8 bytes of the RAW value, never of the rendering.
  public let rawBytes: Int
  /// Whole `Character`s represented. A partial grapheme is not a represented
  /// one: calling it represented would tell a caller it holds a character it
  /// does not.
  public let charactersRepresented: Int
  /// Raw scalars represented, whole tokens all.
  public let scalarsRepresented: Int
  /// Which bound stopped it.
  public let boundBy: Bound

  /// True exactly when some RAW scalar went unrepresented — including a value
  /// that fits raw and overflows escaped, because that is the truth. A value
  /// transformed but complete is not truncated.
  public var truncated: Bool {
    scalarsRepresented < rawScalars
  }

  /// How many whole raw characters were left out.
  public var charactersElided: Int {
    rawCharacters - charactersRepresented
  }

  /// The only way the wire text leaves this type, and it leaves already
  /// rendered — `Excerpt` maps this case straight to a string.
  public var display: JSON {
    .display(wire)
  }

  /// The same escaped, bounded content WITHOUT the bidi frame, for a field a
  /// model reads inside a JSON string rather than a person reading a row.
  ///
  /// The escaping is the guarantee that stays: every bidi control, carriage
  /// return and terminal escape the caller sent is a visible token, so no
  /// active control of theirs reaches the wire, and the JSON string's own
  /// quotes say where the value ends. A field rendered `keepingLayout` keeps
  /// its line feeds and tabs, which JSON carries as `\n` and `\t`. What the frame added — keeping plain right-to-left
  /// letters from visually reordering a neighbouring ASCII row — has no row to
  /// protect inside a JSON string, and a model reads logical order; the frame
  /// only reached it as two stray invisible characters it then repeated.
  public var unframed: JSON {
    .display(content)
  }

  /// The one way in.
  ///
  /// - Parameters:
  ///   - raw: the caller's value, exactly as it was stored.
  ///   - characters: a whole-`Character` cap, or `nil` for a scalar-token walk.
  ///     A cap makes this a recognisable HEAD and never splits a grapheme; no
  ///     cap makes it a byte-bounded preview that cuts between scalars.
  ///   - budget: the escaped content budget, in bytes, framing excluded.
  ///   - keepingLayout: line feeds and tabs travel as themselves, for a field
  ///     read inside a JSON string (`HostileScalars.layout`).
  public init(
    _ raw: String,
    characters: Int? = nil,
    within budget: Int,
    keepingLayout: Bool = false,
  ) {
    // Every budget in the package is a compile-time constant, so a budget below
    // one whole token is a programmer error rather than a runtime path — and it
    // would be a bound honoured with its purpose defeated.
    precondition(
      budget >= HostileScalars.largestTokenBytes,
      "a field budget below one whole token cannot promise progress",
    )
    rawCharacters = raw.count
    rawScalars = raw.unicodeScalars.count
    rawBytes = raw.utf8.count
    let walk = characters.map {
      Self.head(of: raw, characters: $0, within: budget, keepingLayout: keepingLayout)
    } ?? Self.preview(of: raw, within: budget, keepingLayout: keepingLayout)
    charactersRepresented = characters == nil
      ? Self.wholeCharacters(of: raw, within: walk.scalars)
      : walk.characters
    scalarsRepresented = walk.scalars
    boundBy = walk.bound
    content = String(walk.content)
    wire = String(HostileScalars.isolateOpen) + content + String(HostileScalars.isolateClose)
  }

  /// A recognisable HEAD: whole `Character`s while BOTH bounds allow it, so no
  /// grapheme is ever cut in half — there is no honest spelling of half a family
  /// emoji.
  private static func head(
    of raw: String,
    characters cap: Int,
    within budget: Int,
    keepingLayout: Bool,
  ) -> Walk {
    var content = String.UnicodeScalarView()
    var spent = 0
    var characters = 0
    var scalars = 0
    walk: for character in raw {
      // The character cap FIRST, before the next character is measured: a head
      // that has taken everything it was asked for is finished whatever the next
      // character costs.
      if characters == cap {
        return Walk(content, characters: characters, scalars: scalars, bound: .characters)
      }
      let width = HostileScalars.width(of: character, keepingLayout: keepingLayout)
      // Checked BEFORE appending. A budget checked afterwards is a budget already
      // overspent, and one grapheme can overspend it by twenty thousand bytes.
      if spent + width > budget {
        // Fall back inside this one character only when nothing whole has been
        // taken; otherwise the head ends at the last character that fit, which
        // is the honest cut. Falling back with a whole boundary right behind it
        // would split a grapheme for no reason.
        guard characters == 0 else {
          return Walk(content, characters: characters, scalars: scalars, bound: .bytes)
        }
        for scalar in character.unicodeScalars {
          let scalarWidth = HostileScalars.width(of: scalar, keepingLayout: keepingLayout)
          guard spent + scalarWidth <= budget else { break walk }
          append(scalar, to: &content, keepingLayout: keepingLayout)
          spent += scalarWidth
          scalars += 1
        }
        break
      }
      for scalar in character.unicodeScalars {
        append(scalar, to: &content, keepingLayout: keepingLayout)
        scalars += 1
      }
      spent += width
      characters += 1
    }
    return Walk(
      content,
      characters: characters,
      scalars: scalars,
      bound: scalars == raw.unicodeScalars.count ? .none : .bytes,
    )
  }

  /// A byte-bounded PREVIEW that cuts between scalars, because a row's budget is
  /// a byte budget and nothing else.
  private static func preview(
    of raw: String,
    within budget: Int,
    keepingLayout: Bool,
  ) -> Walk {
    var content = String.UnicodeScalarView()
    var spent = 0
    var scalars = 0
    for scalar in raw.unicodeScalars {
      let width = HostileScalars.width(of: scalar, keepingLayout: keepingLayout)
      guard spent + width <= budget else {
        return Walk(content, characters: 0, scalars: scalars, bound: .bytes)
      }
      append(scalar, to: &content, keepingLayout: keepingLayout)
      spent += width
      scalars += 1
    }
    return Walk(content, characters: 0, scalars: scalars, bound: .none)
  }

  /// How many whole `Character`s the first `scalars` scalars of `raw` cover. A
  /// grapheme half inside the cut is not covered, which is the same rule the
  /// capped walk applies — counted here because the scalar walk cuts between
  /// scalars on purpose and still has to report characters honestly.
  private static func wholeCharacters(of raw: String, within scalars: Int) -> Int {
    var seen = 0
    var whole = 0
    for character in raw {
      let next = seen + character.unicodeScalars.count
      guard next <= scalars else { break }
      seen = next
      whole += 1
    }
    return whole
  }

  private static func append(
    _ scalar: Unicode.Scalar,
    to content: inout String.UnicodeScalarView,
    keepingLayout: Bool,
  ) {
    if HostileScalars.requiresEscape(scalar, keepingLayout: keepingLayout) {
      content.append(contentsOf: HostileScalars.token(scalar).unicodeScalars)
    } else {
      content.append(scalar)
    }
  }
}
