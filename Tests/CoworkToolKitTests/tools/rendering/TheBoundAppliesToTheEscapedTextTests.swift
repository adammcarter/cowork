import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import Testing
import TestSupport

@Suite("tools.rendering.the-bound-applies-to-the-escaped-text")
struct TheBoundAppliesToTheEscapedTextTests {
  // @use-case:tools.rendering.the-bound-applies-to-the-escaped-text#unit-tests.a-value-that-fits-raw-and-overflows-escaped-is-still-bounded
  @Test func `a value that fits raw and overflows escaped is still bounded`() throws {
    // 2048 ESC characters are 2048 raw bytes and 12,288 rendered ones. A bound
    // spent on the raw value would let six times the budget onto the wire.
    let escapes = String(repeating: "\u{1B}", count: 2048)
    let field = RenderedField(escapes, within: 256)
    let content = try Self.inside(#require(field.display.string))
    #expect(content.utf8.count <= 256)
    #expect(field.truncated)
    #expect(field.rawBytes == 2048)
    #expect(field.scalarsRepresented == 256 / #"\u{1B}"#.utf8.count)
  }

  // @use-case:end tools.rendering.the-bound-applies-to-the-escaped-text#unit-tests.a-value-that-fits-raw-and-overflows-escaped-is-still-bounded

  // @use-case:tools.rendering.the-bound-applies-to-the-escaped-text#unit-tests.no-field-ever-ends-in-a-partial-token
  @Test(arguments: [10, 11, 17, 63, 64, 255, 256, 4096])
  func `no field ever ends in a partial token`(budget: Int) throws {
    for source in Self.expanding {
      let content = try Self.inside(#require(RenderedField(source, within: budget).display.string))
      #expect(content.utf8.count <= budget, "budget \(budget) overspent")
      // `tokensAreWhole` is the check, not a trailing-backslash one: five whole
      // `\\` tokens legitimately end in a backslash, and the question is whether
      // every backslash OPENS a complete token.
      #expect(Self.tokensAreWhole(content), "a partial token at budget \(budget)")
      #expect(content.unicodeScalars.allSatisfy { $0.value != 0xFFFD })
    }
  }

  // @use-case:end tools.rendering.the-bound-applies-to-the-escaped-text#unit-tests.no-field-ever-ends-in-a-partial-token

  // @use-case:tools.rendering.the-bound-applies-to-the-escaped-text#unit-tests.truncation-is-counted-in-raw-scalars-while-the-head-is-measured-escaped
  @Test func `truncation is counted in raw scalars while the head is measured escaped`() {
    let clean = String(repeating: "a", count: 100)
    let whole = RenderedField(clean, within: 256)
    #expect(!whole.truncated)
    #expect(whole.rawScalars == 100)
    #expect(whole.rawBytes == 100)
    #expect(whole.boundBy == .none)

    // Transformed but complete is NOT truncated: the flag says something about
    // the value, not about whether the rendering differs from it.
    let backslashes = String(repeating: "\\", count: 100)
    let complete = RenderedField(backslashes, within: 256)
    #expect(!complete.truncated)
    #expect(complete.rawBytes == 100)
    #expect(complete.scalarsRepresented == 100)

    let overflow = RenderedField(String(repeating: "\\", count: 200), within: 256)
    #expect(overflow.truncated)
    #expect(overflow.rawScalars == 200)
    #expect(overflow.rawBytes == 200)
    #expect(overflow.scalarsRepresented == 128)
    #expect(overflow.boundBy == .bytes)
  }

  // @use-case:end tools.rendering.the-bound-applies-to-the-escaped-text#unit-tests.truncation-is-counted-in-raw-scalars-while-the-head-is-measured-escaped

  // @use-case:tools.rendering.the-bound-applies-to-the-escaped-text#unit-tests.a-grapheme-flood-stays-bounded-and-cuts-between-scalars
  @Test func `a grapheme flood stays bounded and cuts between scalars`() throws {
    // One Character can carry ten thousand combining marks, so a character cap
    // is not a bound at all in the case that matters.
    let flood = "e" + String(repeating: "\u{0301}", count: 10000)
    #expect(flood.count == 1)
    let field = RenderedField(flood, characters: 280, within: 4096)
    let content = try Self.inside(#require(field.display.string))
    #expect(content.utf8.count <= 4096)
    #expect(field.truncated)
    // Nothing WHOLE was represented, and the caller is told exactly that rather
    // than being handed a partial grapheme counted as one.
    #expect(field.charactersRepresented == 0)
    #expect(field.boundBy == .bytes)
    #expect(Self.tokensAreWhole(content))
    #expect(!content.unicodeScalars.contains("\u{FFFD}"))
  }

  // @use-case:end tools.rendering.the-bound-applies-to-the-escaped-text#unit-tests.a-grapheme-flood-stays-bounded-and-cuts-between-scalars

  // @use-case:tools.rendering.the-bound-applies-to-the-escaped-text#unit-tests.every-field-hostile-at-maximum-still-fits-the-encoded-answer
  @Test func `every field hostile at maximum still fits the encoded answer`() async throws {
    let rig = ToolsRig()
    let hostile = String(repeating: "\u{1B}\\\u{202E}", count: 4096)
    await rig.daemon.setResult(.status(Self.record(hostile: hostile)))
    let response = await rig.call("dispatch_status", arguments: ["id": .string(ToolsRig.id)])
    #expect(response["result"]["isError"] == false)
    let encoded = try response["result"].bytes().count
    #expect(encoded < 4 * 1024 * 1024 - 1024, "the maximum row does not fit the wire ceiling")
    let content = response["result"]["structuredContent"]
    #expect(try #require(content["task-display"].string).utf8.count <= 4096 + Self.frameBytes)
    for key in ["intent-display", "backend-display", "workspace-display"] {
      #expect(try #require(content[key].string).utf8.count <= 256 + Self.frameBytes)
    }
    #expect(content["task-truncated"] == true)
    #expect(content["workspace-truncated"] == true)
    #expect(content["task-bytes"] == .integer(Int64(hostile.utf8.count)))
    #expect(content["task-scalars"] == .integer(Int64(hostile.unicodeScalars.count)))
    await rig.close()
  }
  // @use-case:end tools.rendering.the-bound-applies-to-the-escaped-text#unit-tests.every-field-hostile-at-maximum-still-fits-the-encoded-answer
}

private extension TheBoundAppliesToTheEscapedTextTests {
  static let frameBytes = 6

  /// Values whose rendering is longer than the value: every one of these has to
  /// survive a cut at any budget without ever ending mid-token.
  static let expanding = [
    String(repeating: "\u{1B}", count: 300),
    String(repeating: "\\", count: 300),
    String(repeating: "\u{10FFFE}", count: 60),
    String(repeating: "a\u{200D}", count: 150),
    "e" + String(repeating: "\u{0301}", count: 500),
    String(repeating: "🧑🏽‍💻", count: 40),
  ]

  /// Whether every backslash in the content opens a whole token — `\\`, or
  /// `\u{` followed by hexadecimal and a closing brace.
  static func tokensAreWhole(_ content: String) -> Bool {
    var scalars = Array(content.unicodeScalars)[...]
    while let first = scalars.first {
      scalars = scalars.dropFirst()
      guard first == "\\" else { continue }
      if scalars.first == "\\" {
        scalars = scalars.dropFirst()
        continue
      }
      guard scalars.first == "u", scalars.dropFirst().first == "{" else { return false }
      scalars = scalars.dropFirst(2)
      var digits = 0
      while let digit = scalars.first, digit != "}" {
        guard digit.properties.isASCIIHexDigit else { return false }
        digits += 1
        scalars = scalars.dropFirst()
      }
      guard digits > 0, scalars.first == "}" else { return false }
      scalars = scalars.dropFirst()
    }
    return true
  }

  static func inside(_ value: String) -> String {
    String(String.UnicodeScalarView(value.unicodeScalars.dropFirst().dropLast()))
  }

  static func record(hostile: String) -> Record {
    var record = Record(
      id: ToolsRig.record.id,
      backend: hostile,
      intent: hostile,
      origin: ToolsRig.record.origin,
      startedAt: ToolsRig.record.startedAt,
      task: hostile,
      tags: [hostile, hostile, hostile],
    )
    record.launchFacts = LaunchFacts(
      workspace: hostile,
      backendFingerprint: "fingerprint",
      workers: "workers",
    )
    return record
  }
}
