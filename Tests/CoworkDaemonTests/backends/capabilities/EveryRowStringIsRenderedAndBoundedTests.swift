import CoworkConfig
import Foundation
import Testing
import TestSupport
@testable import CoworkContract
@testable import CoworkDaemon

@Suite("backends.capabilities.every-row-string-is-rendered-and-bounded")
struct EveryRowStringIsRenderedAndBoundedTests {
  // @use-case:backends.capabilities.every-row-string-is-rendered-and-bounded#unit-tests.a-configured-value-travels-under-a-display-key-framed-exactly-once
  @Test func `a configured value travels under a display key, framed exactly once`()
    async throws
  {
    let row = try #require(await listing().first { $0.id.hasPrefix("cli-") })
    #expect(row.idDisplay.hasPrefix(BackendRendering.isolateStart))
    #expect(row.idDisplay.hasSuffix(BackendRendering.isolateEnd))
    #expect(row.idDisplay.components(separatedBy: BackendRendering.isolateStart).count == 2)
    // The raw id is untouched: it is what a caller dispatches with.
    #expect(row.id.unicodeScalars.contains { $0.value == 0x202E })
  }

  // @use-case:end backends.capabilities.every-row-string-is-rendered-and-bounded#unit-tests.a-configured-value-travels-under-a-display-key-framed-exactly-once

  // @use-case:backends.capabilities.every-row-string-is-rendered-and-bounded#unit-tests.a-hostile-scalar-arrives-as-a-visible-escape-and-never-as-itself
  @Test func `a hostile scalar arrives as a visible escape and never as itself`() async throws {
    let row = try #require(await listing().first { $0.id.hasPrefix("cli-") })
    #expect(row.idDisplay.contains("\\u{202E}"))
    let inner = row.idDisplay
      .dropFirst().dropLast()
    #expect(!inner.unicodeScalars.contains { $0.value == 0x202E })
  }

  // @use-case:end backends.capabilities.every-row-string-is-rendered-and-bounded#unit-tests.a-hostile-scalar-arrives-as-a-visible-escape-and-never-as-itself

  // @use-case:backends.capabilities.every-row-string-is-rendered-and-bounded#unit-tests.a-backslash-renders-as-two-so-a-display-decodes-to-one-source-text
  @Test func `a backslash renders as two, so a display decodes to one source text`() {
    let (single, _) = BackendRendering.display("a\\b")
    let (doubled, _) = BackendRendering.display("a\\\\b")
    #expect(single.contains("a\\\\b"))
    #expect(doubled.contains("a\\\\\\\\b"))
    #expect(single != doubled)
  }

  // @use-case:end backends.capabilities.every-row-string-is-rendered-and-bounded#unit-tests.a-backslash-renders-as-two-so-a-display-decodes-to-one-source-text

  // @use-case:backends.capabilities.every-row-string-is-rendered-and-bounded#unit-tests.ordinary-right-to-left-text-is-framed-and-not-escaped
  @Test func `ordinary right-to-left text is framed and not escaped`() async throws {
    let row = try #require(await listing().first { $0.id == Self.rightToLeft })
    #expect(row.idDisplay.contains("مساعد"))
    #expect(!row.idDisplay.contains("\\u{"))
    #expect(!row.truncated)
  }

  // @use-case:end backends.capabilities.every-row-string-is-rendered-and-bounded#unit-tests.ordinary-right-to-left-text-is-framed-and-not-escaped

  // @use-case:backends.capabilities.every-row-string-is-rendered-and-bounded#unit-tests.an-oversized-value-is-bounded-and-the-row-says-it-was-cut
  @Test func `an oversized value is bounded and the row says it was cut`() async throws {
    let row = try #require(await listing().first { $0.id.hasPrefix("long") })
    #expect(row.truncated)
    #expect(row.idDisplay.count <= BackendRendering.valueCeiling + 2)
    #expect(row.id.count > BackendRendering.valueCeiling)
  }

  // @use-case:end backends.capabilities.every-row-string-is-rendered-and-bounded#unit-tests.an-oversized-value-is-bounded-and-the-row-says-it-was-cut

  // @use-case:backends.capabilities.every-row-string-is-rendered-and-bounded#unit-tests.every-encoded-row-stays-under-the-row-ceiling
  @Test func `every encoded row stays under the row ceiling`() async throws {
    let encoder = JSONEncoder()
    for row in try await listing() {
      let bytes = try encoder.encode(row).count
      #expect(bytes <= BackendRendering.rowCeiling, "\(row.id.prefix(20)) encoded to \(bytes)")
    }
  }

  // @use-case:end backends.capabilities.every-row-string-is-rendered-and-bounded#unit-tests.every-encoded-row-stays-under-the-row-ceiling

  // @use-case:backends.capabilities.every-row-string-is-rendered-and-bounded#unit-tests.a-control-scalar-is-escaped-too
  @Test func `a control scalar is escaped too`() {
    let (rendered, truncated) = BackendRendering.display("a\u{0007}\u{001B}b")
    #expect(rendered.contains("\\u{0007}"))
    #expect(rendered.contains("\\u{001B}"))
    #expect(!truncated)
  }
  // @use-case:end backends.capabilities.every-row-string-is-rendered-and-bounded#unit-tests.a-control-scalar-is-escaped-too
}

private extension EveryRowStringIsRenderedAndBoundedTests {
  /// Three names a configuration file can really hold: one carrying a bidi
  /// override, one in ordinary Arabic, and one longer than any filesystem
  /// produces.
  static let hostile = "cli-\u{202E}edirrevo-\\danger"
  static let rightToLeft = "مساعد"
  static let oversized = "long-" + String(repeating: "x", count: 900)

  func listing() async throws -> [BackendDescription] {
    let rig = try await BackendListingRig.open(configuration: Configuration(
      schemaVersion: 1,
      general: General(attachment: .detached),
      clis: [
        Self.hostile: LaunchStage.minimalRow(),
        Self.rightToLeft: LaunchStage.minimalRow(),
        Self.oversized: LaunchStage.minimalRow(),
      ],
    ))
    let rows = try await rig.list().rows
    await rig.close()
    return rows
  }
}
