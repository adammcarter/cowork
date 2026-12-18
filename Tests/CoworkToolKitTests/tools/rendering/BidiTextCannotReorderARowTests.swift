import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import Testing
import TestSupport

@Suite("tools.rendering.bidi-text-cannot-reorder-a-row")
struct BidiTextCannotReorderARowTests {
  // @use-case:tools.rendering.bidi-text-cannot-reorder-a-row#unit-tests.every-display-field-is-framed-once-and-plain-rtl-survives-inside-it
  @Test func `every display field is framed once and plain rtl survives inside it`() async throws {
    let hebrew = "שלום עולם"
    let arabic = "مرحبا بالعالم"
    let rig = ToolsRig()
    await rig.daemon.setResult(.status(Self.record(
      task: hebrew,
      intent: arabic,
      backend: "backend-\(hebrew)",
      workspace: "/work/\(arabic)",
      tags: [hebrew, arabic],
    )))
    let fields = await rig.call("dispatch_status", arguments: ["id": .string(ToolsRig.id)])
    let content = fields["result"]["structuredContent"]
    for key in ["task-display", "intent-display", "backend-display", "workspace-display"] {
      let value = try #require(content[key].string, "\(key) is missing")
      #expect(
        Self.framedOnce(value),
        "\(key) is not framed exactly once: \(value.unicodeScalars.map(\.value))",
      )
    }
    let tags = try #require(content["tags-display"].array)
    #expect(tags.count == 2)
    for tag in tags {
      #expect(try Self.framedOnce(#require(tag.string)))
    }
    // Byte-identical INSIDE the frame: the whole defence for ordinary RTL is
    // that it is isolated, never that it is mangled.
    #expect(try Self.inside(#require(content["task-display"].string)) == hebrew)
    #expect(try Self.inside(#require(content["intent-display"].string)) == arabic)
    #expect(try Self.inside(#require(content["workspace-display"].string)) == "/work/\(arabic)")
    await rig.close()
  }

  // @use-case:end tools.rendering.bidi-text-cannot-reorder-a-row#unit-tests.every-display-field-is-framed-once-and-plain-rtl-survives-inside-it

  // @use-case:tools.rendering.bidi-text-cannot-reorder-a-row#unit-tests.a-caller-cannot-put-an-active-bidi-control-on-the-wire
  @Test(arguments: Self.callerControls)
  func `a caller cannot put an active bidi control on the wire`(control: Unicode.Scalar) async {
    let rig = ToolsRig()
    let hostile = "before\(Character(control))after"
    await rig.daemon.setResult(.status(Self.record(
      task: hostile,
      intent: hostile,
      backend: hostile,
      workspace: hostile,
      tags: [hostile],
    )))
    let response = await rig.call("dispatch_status", arguments: ["id": .string(ToolsRig.id)])
    // Every string leaf of the answer, both views, joined — because the claim is
    // about the whole reply and not about the field somebody remembered.
    let content = Self.leaves(response["result"]).joined(separator: "\u{1}")
    let expected = "\\u{" + String(control.value, radix: 16, uppercase: true) + "}"
    #expect(content.contains(expected), "\(expected) is not on the wire as a visible token")
    // The renderer's own isolates are the only ones left. Every caller-supplied
    // bidi scalar — theirs included — is a token by now, so the count of live
    // U+2068 equals the count of live U+2069 and nothing else is active.
    let open = content.unicodeScalars.filter { $0 == "\u{2068}" }.count
    let close = content.unicodeScalars.filter { $0 == "\u{2069}" }.count
    #expect(open == close, "frames are unbalanced")
    for scalar in Self.callerControls where scalar != "\u{2068}" && scalar != "\u{2069}" {
      #expect(
        !content.unicodeScalars.contains(scalar),
        "a raw \(scalar.value) reached the wire",
      )
    }
    await rig.close()
  }

  // @use-case:end tools.rendering.bidi-text-cannot-reorder-a-row#unit-tests.a-caller-cannot-put-an-active-bidi-control-on-the-wire

  // @use-case:tools.rendering.bidi-text-cannot-reorder-a-row#unit-tests.the-frame-sits-outside-the-content-budget
  @Test func `the frame sits outside the content budget`() throws {
    // A value exactly at the field budget still gets its whole frame: the
    // framing bytes are the renderer's and are not charged to the caller.
    let full = String(repeating: "a", count: Self.fieldBudget)
    let field = RenderedField(full, within: Self.fieldBudget)
    let wire = try #require(field.display.string)
    #expect(!field.truncated)
    #expect(Self.inside(wire) == full)
    #expect(wire.utf8.count == full.utf8.count + Self.frameBytes)
  }

  // @use-case:end tools.rendering.bidi-text-cannot-reorder-a-row#unit-tests.the-frame-sits-outside-the-content-budget

  // @use-case:tools.rendering.bidi-text-cannot-reorder-a-row#unit-tests.stripping-the-frames-leaves-the-controls-escaped-and-the-rows-fixed
  @Test func `stripping the frames leaves the controls escaped and the rows fixed`() async throws {
    // The stated fallback for a renderer that does not conform to the isolate
    // algorithm, and no stronger claim than this one is made there.
    let hostile = "a\u{202E}b\nc"
    let rig = ToolsRig()
    await rig.daemon.setResult(.status(Self.record(task: hostile, intent: hostile)))
    let response = await rig.call("dispatch_status", arguments: ["id": .string(ToolsRig.id)])
    let text = try #require(response["result"]["content"][0]["text"].string)
    let rows = text.split(separator: "\n", omittingEmptySubsequences: false).count
    let stripped = String(String.UnicodeScalarView(
      text.unicodeScalars.filter { $0 != "\u{2068}" && $0 != "\u{2069}" },
    ))
    #expect(stripped.split(separator: "\n", omittingEmptySubsequences: false).count == rows)
    #expect(stripped.contains("\\u{202E}"))
    #expect(!stripped.unicodeScalars.contains("\u{202E}"))
    await rig.close()
  }
  // @use-case:end tools.rendering.bidi-text-cannot-reorder-a-row#unit-tests.stripping-the-frames-leaves-the-controls-escaped-and-the-rows-fixed
}

private extension BidiTextCannotReorderARowTests {
  /// Every bidi control a caller can write: the embeddings and overrides, the
  /// pop, the four isolates and the three marks.
  static let callerControls: [Unicode.Scalar] = [
    "\u{202A}", "\u{202B}", "\u{202C}", "\u{202D}", "\u{202E}",
    "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}",
    "\u{200E}", "\u{200F}", "\u{061C}",
  ]

  /// FSI and PDI are three UTF-8 bytes each.
  static let frameBytes = 6

  /// The short-field budget the projection spends on a backend, intent, tag or
  /// workspace, stated here because the test measures the frame against it.
  static let fieldBudget = 256

  /// Every string that actually travels, in either view.
  static func leaves(_ value: JSON) -> [String] {
    switch value {
    case let .string(text), let .display(text): [text]
    case let .array(items): items.flatMap(leaves)
    case let .object(fields): fields.keys.sorted().flatMap { leaves(fields[$0] ?? .null) }
    default: []
    }
  }

  static func framedOnce(_ value: String) -> Bool {
    let scalars = Array(value.unicodeScalars)
    guard scalars.first == "\u{2068}", scalars.last == "\u{2069}" else { return false }
    return scalars.dropFirst().dropLast().allSatisfy { $0 != "\u{2068}" && $0 != "\u{2069}" }
  }

  static func inside(_ value: String) -> String {
    String(String.UnicodeScalarView(value.unicodeScalars.dropFirst().dropLast()))
  }

  static func record(
    task: String? = nil,
    intent: String = "Read testing",
    backend: String = "backend",
    workspace: String? = nil,
    tags: [String]? = nil,
  ) -> Record {
    var record = Record(
      id: ToolsRig.record.id,
      backend: backend,
      intent: intent,
      origin: ToolsRig.record.origin,
      startedAt: ToolsRig.record.startedAt,
      task: task,
      tags: tags,
    )
    if let workspace {
      record.launchFacts = LaunchFacts(
        workspace: workspace,
        backendFingerprint: "fingerprint",
        workers: "workers",
      )
    }
    return record
  }
}
