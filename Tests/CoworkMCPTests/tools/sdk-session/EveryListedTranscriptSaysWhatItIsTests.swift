import CoworkContract
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite(
  "tools.sdk-session.every-listed-transcript-says-what-it-is",
  .timeLimit(.minutes(1)),
)
struct EveryListedTranscriptSaysWhatItIsTests {
  // @use-case:tools.sdk-session.every-listed-transcript-says-what-it-is#unit-tests.running-titled-and-described
  @Test
  func `a running dispatch's transcripts are titled and described, with no size or time`(
  ) async {
    let rig = ToolsRig()
    await rig.daemon.setResult(Self.listed(Self.running))

    let reply = await rig.request("resources/list")

    #expect(reply["result"]["resources"] == Self.runningEntries)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.every-listed-transcript-says-what-it-is#unit-tests.running-titled-and-described

  // @use-case:tools.sdk-session.every-listed-transcript-says-what-it-is#unit-tests.finished-says-when
  @Test
  func `a finished dispatch's transcripts say when settlement sealed them`() async {
    let rig = ToolsRig()
    await rig.daemon.setResult(Self.listed(Self.finished))

    let reply = await rig.request("resources/list")

    let entries = reply["result"]["resources"].array ?? []
    #expect(entries.count == 2)
    for entry in entries {
      #expect(entry["annotations"] == ["lastModified": "2025-12-21T00:00:01Z"])
      #expect(entry["size"] == .null)
    }
    await rig.close()
  }

  // @use-case:end tools.sdk-session.every-listed-transcript-says-what-it-is#unit-tests.finished-says-when

  // @use-case:tools.sdk-session.every-listed-transcript-says-what-it-is#unit-tests.hostile-intent-rendered
  @Test
  func `an intent with controls in it is shown escaped, bounded and framed`() async throws {
    let rig = ToolsRig()
    await rig.daemon.setResult(Self.listed(Self.hostile))

    let reply = await rig.request("resources/list")

    let title = try #require(reply["result"]["resources"][0]["title"].string)
    let description = try #require(reply["result"]["resources"][0]["description"].string)
    #expect(title == Self.hostileTitle)
    #expect(!title.unicodeScalars.contains { Self.callerControls.contains($0) })
    #expect(title.unicodeScalars.count < Self.hostileIntent.unicodeScalars.count)
    #expect(description == Self.description("Standard output"))
    await rig.close()
  }
  // @use-case:end tools.sdk-session.every-listed-transcript-says-what-it-is#unit-tests.hostile-intent-rendered
}

private extension EveryListedTranscriptSaysWhatItIsTests {
  /// Cowork's own bidi frame around a caller's value.
  static let open = "\u{2068}"
  static let close = "\u{2069}"

  static let runningEntries: JSON = [
    [
      "description": .string(description("Standard output")),
      "mimeType": "text/plain; charset=utf-8",
      "name": "d_00000000000000000000000001/stdout",
      "title": .string(open + "Read testing" + close + " · stdout"),
      "uri": "cowork://dispatch/d_00000000000000000000000001/stdout",
    ],
    [
      "description": .string(description("Standard error")),
      "mimeType": "text/plain; charset=utf-8",
      "name": "d_00000000000000000000000001/stderr",
      "title": .string(open + "Read testing" + close + " · stderr"),
      "uri": "cowork://dispatch/d_00000000000000000000000001/stderr",
    ],
  ]

  static let hostileIntent = "\u{1B}[31mred\u{202E}gnp\nexe" + String(repeating: "a", count: 300)

  /// The short-field budget cowork holds a caller's value to.
  static let shortFieldBytes = 256

  static let callerControls: Set<Unicode.Scalar> = ["\u{1B}", "\u{202E}", "\n"]

  static var hostileTitle: String {
    (RenderedField(hostileIntent, within: shortFieldBytes).display.string ?? "")
      + " · stdout"
  }

  static var running: Record {
    ToolsRig.record
  }

  static var finished: Record {
    record(
      intent: "Read testing",
      completion: Completion(at: Date(timeIntervalSince1970: 1_766_275_201), processObserved: true),
    )
  }

  static var hostile: Record {
    record(intent: hostileIntent, completion: nil)
  }

  static func description(_ stream: String) -> String {
    stream + " of dispatch d_00000000000000000000000001, as cowork keeps it; "
      + "read the header before the payload."
  }

  static func record(intent: String, completion: Completion?) -> Record {
    let base = ToolsRig.record
    return Record(
      id: base.id,
      backend: base.backend,
      intent: intent,
      origin: base.origin,
      startedAt: base.startedAt,
      pid: base.pid,
      completion: completion,
    )
  }

  static func listed(_ record: Record) -> RegistryResult {
    .listed(token: "snap", records: [record], nextOffset: nil, refusals: [])
  }
}
