import CoworkFailures
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import Testing
import TestSupport

@Suite("tools.rendering.hostile-scalars-arrive-visibly-escaped")
struct HostileScalarsArriveVisiblyEscapedTests {
  // @use-case:tools.rendering.hostile-scalars-arrive-visibly-escaped#unit-tests.each-hostile-scalar-has-exactly-one-spelling
  /// The canonical spelling, computed here rather than borrowed: uppercase
  /// hexadecimal, no leading zeroes, one closing brace, and `\\` for a literal
  /// backslash. A test that asked the renderer what it renders would pass
  /// against any grammar at all.
  @Test(arguments: [
    ("\u{0}", #"\u{0}"#), ("\u{1B}", #"\u{1B}"#), ("\n", #"\u{A}"#), ("\r", #"\u{D}"#),
    ("\t", #"\u{9}"#), ("\u{7F}", #"\u{7F}"#), ("\u{85}", #"\u{85}"#), ("\u{9B}", #"\u{9B}"#),
    ("\u{200B}", #"\u{200B}"#), ("\u{200D}", #"\u{200D}"#), ("\u{2028}", #"\u{2028}"#),
    ("\u{2029}", #"\u{2029}"#), ("\u{FEFF}", #"\u{FEFF}"#), ("\u{FFFE}", #"\u{FFFE}"#),
    ("\u{FFFF}", #"\u{FFFF}"#), ("\u{115F}", #"\u{115F}"#), ("\u{E0041}", #"\u{E0041}"#),
    ("\\", #"\\"#),
  ])
  func `each hostile scalar has exactly one spelling`(source: String, token: String) async throws {
    let rendered = try #require(await Self.wire(intent: source)["intent-display"].string)
    #expect(Self.inside(rendered) == token)
  }

  // @use-case:end tools.rendering.hostile-scalars-arrive-visibly-escaped#unit-tests.each-hostile-scalar-has-exactly-one-spelling

  // @use-case:tools.rendering.hostile-scalars-arrive-visibly-escaped#unit-tests.clean-text-arrives-byte-identical
  @Test(arguments: [
    "plain ascii", "café résumé", "日本語のテキスト", "ordinary 🙂 emoji",
    "שלום עולם", "مرحبا بالعالم", "Ω≈ç√∫˜µ",
  ])
  func `clean text arrives byte identical`(clean: String) async throws {
    let fields = await Self.wire(intent: clean, backend: clean, task: clean)
    #expect(try Self.inside(#require(fields["intent-display"].string)) == clean)
    #expect(try Self.inside(#require(fields["backend-display"].string)) == clean)
    #expect(try Self.inside(#require(fields["task-display"].string)) == clean)
  }

  // @use-case:end tools.rendering.hostile-scalars-arrive-visibly-escaped#unit-tests.clean-text-arrives-byte-identical

  // @use-case:tools.rendering.hostile-scalars-arrive-visibly-escaped#unit-tests.a-zwj-sequence-shows-its-joiner
  @Test func `a zwj sequence shows its joiner`() async throws {
    // A joiner is a format character and it is in the profile, so an emoji
    // sequence held together by one renders its joiner visibly. The exact
    // sequence stays behind the exact-task detail; a listing shows the seam.
    let sequence = "🧑🏽‍💻"
    let rendered = try Self.inside(#require(await Self.wire(intent: sequence)["intent-display"]
        .string))
    #expect(rendered.contains(#"\u{200D}"#))
    #expect(Self.decode(rendered) == sequence)
  }

  // @use-case:end tools.rendering.hostile-scalars-arrive-visibly-escaped#unit-tests.a-zwj-sequence-shows-its-joiner

  // @use-case:tools.rendering.hostile-scalars-arrive-visibly-escaped#unit-tests.the-grammar-is-injective
  @Test func `the grammar is injective`() async throws {
    // A real ESC, the six characters a caller can type, and a backslash in front
    // of them. Without `\\` escaping itself the first two are the same six bytes
    // on the wire and a reader cannot tell a rendering from the text it renders.
    let real = try #require(await Self.wire(intent: "\u{1B}")["intent-display"].string)
    let typed = try #require(await Self.wire(intent: #"\u{1B}"#)["intent-display"].string)
    let doubled = try #require(await Self.wire(intent: #"\\u{1B}"#)["intent-display"].string)
    #expect(Self.inside(real) == #"\u{1B}"#)
    #expect(Self.inside(typed) == #"\\u{1B}"#)
    #expect(Self.inside(doubled) == #"\\\\u{1B}"#)
    #expect(Set([real, typed, doubled]).count == 3)
    for source in ["\u{1B}", #"\u{1B}"#, #"\\u{1B}"#] {
      let field = try #require(await Self.wire(intent: source)["intent-display"].string)
      #expect(Self.decode(Self.inside(field)) == source, "the rendering does not decode back")
    }
  }

  // @use-case:end tools.rendering.hostile-scalars-arrive-visibly-escaped#unit-tests.the-grammar-is-injective

  // @use-case:tools.rendering.hostile-scalars-arrive-visibly-escaped#unit-tests.no-raw-control-reaches-either-view
  @Test func `no raw control reaches either view`() async throws {
    let ansi = "\u{1B}[2J\u{1B}[1;1H fake: cleared\u{1B}]0;title\u{7}"
    let breaks = "a\nb\r\nc\u{85}d\u{2028}e\u{2029}f"
    let rig = ToolsRig()
    await rig.daemon.setResult(.status(Self.record(
      task: ansi,
      intent: breaks,
      backend: "\u{0}\u{1}\u{2}",
      tags: [ansi, breaks],
    )))
    let response = await rig.call("dispatch_status", arguments: ["id": .string(ToolsRig.id)])
    let text = try #require(response["result"]["content"][0]["text"].string)
    // The structured view, every leaf; and the text view line by line, because
    // the newlines BETWEEN its lines are the renderer's own layout and the only
    // ones there are.
    for leaf in Self.leaves(response["result"]["structuredContent"])
      + text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    {
      for scalar in leaf.unicodeScalars where Self.mustNotTravelRaw(scalar) {
        Issue.record("a raw \(scalar.value) reached the wire in \(leaf.debugDescription)")
      }
    }
    #expect(text.contains(#"\u{1B}"#))
    await rig.close()

    // Line endings are the whole point of that family: an answer's row count is
    // the renderer's, and no caller adds one — complete fake key lines or not.
    let clean = ToolsRig()
    await clean.daemon.setResult(.status(Self.record(
      task: "task",
      intent: "intent",
      backend: "backend",
      tags: ["one", "two"],
    )))
    let plain = await clean.call("dispatch_status", arguments: ["id": .string(ToolsRig.id)])
    let plainText = try #require(plain["result"]["content"][0]["text"].string)
    #expect(Self.rows(text) == Self.rows(plainText))
    await clean.close()
  }

  // @use-case:end tools.rendering.hostile-scalars-arrive-visibly-escaped#unit-tests.no-raw-control-reaches-either-view

  // @use-case:tools.rendering.hostile-scalars-arrive-visibly-escaped#unit-tests.invalid-utf8-replaced-at-the-record-boundary-still-renders-visibly
  @Test func `invalid utf8 replaced at the record boundary still renders visibly`() async throws {
    // Invalid UTF-8 never becomes a Swift String unchanged: the decoder replaces
    // it with U+FFFD, which is not in the escape profile and must therefore
    // arrive as itself rather than silently disappearing.
    let replaced = String(decoding: [0x61, 0xC3, 0x28, 0x62], as: UTF8.self)
    let fields = await Self.wire(intent: replaced)
    #expect(try Self.inside(#require(fields["intent-display"].string)) == replaced)
    #expect(replaced.unicodeScalars.contains("\u{FFFD}"))
  }
  // @use-case:end tools.rendering.hostile-scalars-arrive-visibly-escaped#unit-tests.invalid-utf8-replaced-at-the-record-boundary-still-renders-visibly
}

private extension HostileScalarsArriveVisiblyEscapedTests {
  /// What may never travel as itself: the C0 and C1 controls, the bidi and other
  /// format characters, the line and paragraph separators. Spelled by value
  /// rather than by asking the renderer's own predicate.
  static func mustNotTravelRaw(_ scalar: Unicode.Scalar) -> Bool {
    // The renderer's own frame is the one exception, and it is the renderer's.
    if scalar == "\u{2068}" || scalar == "\u{2069}" {
      return false
    }
    return switch scalar.value {
    case 0 ..< 0x20, 0x7F ... 0x9F, 0x200B ... 0x200F, 0x202A ... 0x202E,
         0x2028, 0x2029, 0x2060 ... 0x2064, 0x2066 ... 0x206F, 0xFEFF, 0xFFF9 ... 0xFFFB:
      true
    default: false
    }
  }

  /// The grammar read backwards, so a rendering that maps to two source texts —
  /// or to none — fails here rather than looking fine.
  static func decode(_ rendered: String) -> String {
    var source = String.UnicodeScalarView()
    var scalars = Array(rendered.unicodeScalars)[...]
    while let first = scalars.first {
      scalars = scalars.dropFirst()
      guard first == "\\" else {
        source.append(first)
        continue
      }
      if scalars.first == "\\" {
        source.append("\\")
        scalars = scalars.dropFirst()
        continue
      }
      guard scalars.first == "u", scalars.dropFirst().first == "{" else { return "!malformed" }
      scalars = scalars.dropFirst(2)
      var digits = ""
      while let digit = scalars.first, digit != "}" {
        digits.unicodeScalars.append(digit)
        scalars = scalars.dropFirst()
      }
      guard scalars.first == "}", let value = UInt32(digits, radix: 16),
            let scalar = Unicode.Scalar(value)
      else { return "!malformed" }
      scalars = scalars.dropFirst()
      source.append(scalar)
    }
    return String(source)
  }

  static func rows(_ text: String) -> Int {
    text.split(separator: "\n", omittingEmptySubsequences: false).count
  }

  static func leaves(_ value: JSON) -> [String] {
    switch value {
    case let .string(text), let .display(text): [text]
    case let .array(items): items.flatMap(leaves)
    case let .object(fields): fields.keys.sorted().flatMap { leaves(fields[$0] ?? .null) }
    default: []
    }
  }

  static func inside(_ value: String) -> String {
    String(String.UnicodeScalarView(value.unicodeScalars.dropFirst().dropLast()))
  }

  static func wire(
    intent: String,
    backend: String = "backend",
    task: String? = nil,
  ) async -> JSON {
    let rig = ToolsRig()
    await rig.daemon
      .setResult(.status(record(task: task, intent: intent, backend: backend)))
    let response = await rig.call("dispatch_status", arguments: ["id": .string(ToolsRig.id)])
    await rig.close()
    return response["result"]["structuredContent"]
  }

  static func record(
    task: String? = nil,
    intent: String = "Read testing",
    backend: String = "backend",
    tags: [String]? = nil,
  ) -> Record {
    Record(
      id: ToolsRig.record.id,
      backend: backend,
      intent: intent,
      origin: ToolsRig.record.origin,
      startedAt: ToolsRig.record.startedAt,
      task: task,
      tags: tags,
    )
  }
}
