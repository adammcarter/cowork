import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.output.the-end-of-an-output-reads-in-one-call")
struct TheEndOfAnOutputReadsInOneCallTests {
  // @use-case:tools.output.the-end-of-an-output-reads-in-one-call#unit-tests.a-sealed-stream-answers-its-last-bytes
  @Test func `a sealed stream answers its last bytes and no cursor`() async throws {
    let fields = try await readEnd(maxBytes: 4) { rig, record in
      try await rig.stage.output.append(Data("abcdefghij".utf8), to: .stdout, of: record.id)
      try await rig.stage.output.recordEnding(.eof, for: .stdout, of: record.id)
      try await rig.stage.records.end(record.id, with: Ending(state: .succeeded, at: Date()))
      try await rig.stage.output.seal(record.id)
    }
    #expect(fields["text"] == "ghij")
    #expect(fields["offset"] == 6)
    #expect(fields["cursor"] == nil)
    #expect(fields["sealed"] == true)
    #expect(fields["complete-suffix"] == true)
  }

  // @use-case:end tools.output.the-end-of-an-output-reads-in-one-call#unit-tests.a-sealed-stream-answers-its-last-bytes

  // @use-case:tools.output.the-end-of-an-output-reads-in-one-call#unit-tests.a-live-stream-answers-its-newest-bytes-and-reads-on
  @Test func `a live stream answers its newest bytes and a cursor that reads on`() async throws {
    let rig = try await WriteToolsRig.open()
    let record = ToolsRig.record
    try await rig.stage.records.create(record)
    try await rig.stage.output.append(Data("abcdef".utf8), to: .stdout, of: record.id)
    let tool = try outputTool(rig.client)

    let end = await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "source": "stdout",
      "view": "text",
      "from": "end",
      "max_bytes": 2,
    ])
    let fields = end.value["structuredContent"]
    #expect(fields["text"] == "ef")
    #expect(fields["offset"] == 4)
    #expect(fields["sealed"] == false)
    let cursor = try #require(fields["cursor"].string)

    try await rig.stage.output.append(Data("gh".utf8), to: .stdout, of: record.id)
    let next = await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "source": "stdout",
      "view": "text",
      "cursor": .string(cursor),
    ])
    #expect(next.value["structuredContent"]["text"] == "gh")
    #expect(next.value["structuredContent"]["offset"] == 6)
    await rig.close()
  }

  // @use-case:end tools.output.the-end-of-an-output-reads-in-one-call#unit-tests.a-live-stream-answers-its-newest-bytes-and-reads-on

  // @use-case:tools.output.the-end-of-an-output-reads-in-one-call#unit-tests.a-cursor-beside-the-end-or-an-unknown-place-is-refused-unasked
  @Test(arguments: [
    ["from": "end", "cursor": "end"] as JSON,
    ["from": "middle"],
    ["from": 1],
    ["from": ""],
  ])
  func `a cursor beside the end or an unknown place is refused unasked`(extra: JSON) async throws {
    let daemon = MemoryToolDaemon()
    let tool = try outputTool(daemon)
    var arguments: [String: JSON] = ["id": .string(ToolsRig.id), "source": "stdout"]
    for (key, value) in extra.object ?? [:] {
      arguments[key] = value
    }

    let result = await tool.call(arguments: .object(arguments))

    #expect(result.value["isError"] == true)
    #expect(await daemon.recordedAsks.isEmpty)
  }

  // @use-case:end tools.output.the-end-of-an-output-reads-in-one-call#unit-tests.a-cursor-beside-the-end-or-an-unknown-place-is-refused-unasked

  // @use-case:tools.output.the-end-of-an-output-reads-in-one-call#unit-tests.a-real-cursor-beside-the-end-is-refused-unasked
  @Test func `a cursor cowork issued is still refused beside from end`() async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.output(OutputPage(
      bytes: Data("a".utf8),
      offset: 0,
      nextOffset: 1,
      droppedBytes: 0,
      sealed: false,
    )))
    let tool = try outputTool(daemon)
    let first = await tool.call(arguments: ["id": .string(ToolsRig.id), "source": "stdout"])
    let cursor = try #require(first.value["structuredContent"]["cursor"].string)

    let both = await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "source": "stdout",
      "from": "end",
      "cursor": .string(cursor),
    ])

    #expect(both.value["isError"] == true)
    #expect(await daemon.recordedAsks.count == 1)
  }

  // @use-case:end tools.output.the-end-of-an-output-reads-in-one-call#unit-tests.a-real-cursor-beside-the-end-is-refused-unasked

  // @use-case:tools.output.the-end-of-an-output-reads-in-one-call#unit-tests.the-daemon-refuses-an-end-placed-by-an-offset
  @Test func `the daemon refuses an end page placed by an offset`() async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(stage: stage)
    let (running, _) = rig.start()
    let session = await rig.attach()
    try await stage.records.create(ToolsRig.record)
    try await stage.output.append(Data("abcdef".utf8), to: .stdout, of: ToolsRig.record.id)

    await session.ask(.output(
      request: "placed",
      id: ToolsRig.record.id,
      stream: .stdout,
      offset: 3,
      limit: 2,
      from: .end,
    ))

    let answer = await session.answer(for: "placed")
    if case .output = answer?.result {
      Issue.record("an end page was placed by an offset")
    }
    #expect(answer != nil)
    await session.hangUp()
    await rig.stop(running)
  }

  // @use-case:end tools.output.the-end-of-an-output-reads-in-one-call#unit-tests.the-daemon-refuses-an-end-placed-by-an-offset

  // @use-case:tools.output.the-end-of-an-output-reads-in-one-call#unit-tests.the-schema-says-how-to-read-the-end
  @Test func `the schema says how to read the end and where a cursor comes from`() throws {
    let tool = try outputTool(MemoryToolDaemon())
    let properties = tool.schema["inputSchema"]["properties"]

    #expect(properties["from"]["enum"] == ["start", "end"])
    #expect(properties["from"]["description"].string?.contains("end") == true)
    #expect(properties["cursor"]["description"].string?.contains("earlier") == true)
    #expect(tool.schema["description"].string?.contains("from: end") == true)
  }

  // @use-case:end tools.output.the-end-of-an-output-reads-in-one-call#unit-tests.the-schema-says-how-to-read-the-end

  // @use-case:tools.output.the-end-of-an-output-reads-in-one-call#unit-tests.short-empty-trimmed-and-purged-ends
  @Test(arguments: ["short", "empty", "trimmed", "purged"])
  func `short, empty, trimmed and purged streams answer an honest end`(
    _ name: String,
  ) async throws {
    let endCase = expectation(name)
    let fields = try await readEnd(
      maxBytes: 10,
      ceilings: name == "trimmed" ? OutputCeilings(liveBytesPerSource: 4) : .none,
    ) { rig, record in
      try await rig.stage.output.append(
        Data((endCase["written"].string ?? "").utf8),
        to: .stdout,
        of: record.id,
      )
      try await rig.stage.output.recordEnding(.eof, for: .stdout, of: record.id)
      try await rig.stage.records.end(record.id, with: Ending(state: .succeeded, at: Date()))
      try await rig.stage.output.seal(record.id)
      if name == "purged" {
        await rig.stage.output.purge(record.id)
      }
    }
    #expect(fields["state"] == endCase["state"])
    #expect(fields["text"] == endCase["text"])
    #expect(fields["offset"] == endCase["offset"])
    #expect(fields["cursor"] == nil)
  }

  // @use-case:end tools.output.the-end-of-an-output-reads-in-one-call#unit-tests.short-empty-trimmed-and-purged-ends

  // @use-case:tools.output.the-end-of-an-output-reads-in-one-call#unit-tests.an-ask-without-from-reads-from-the-start
  @Test func `an ask that names no place to read from reads from the start`() throws {
    let unplaced = SessionAsk.output(
      request: "r",
      id: ToolsRig.record.id,
      stream: .stdout,
      offset: nil,
      limit: 8,
    )

    let line = try String(decoding: WireCoder().encode(unplaced), as: UTF8.self)
    let decoded = try WireCoder().decode(SessionAsk.self, from: line)

    #expect(!line.contains("from"))
    guard case let .output(_, _, _, _, limit, from) = decoded else {
      Issue.record("an output ask naming no place did not decode")
      return
    }
    #expect(limit == 8)
    #expect(from == nil)
  }
  // @use-case:end tools.output.the-end-of-an-output-reads-in-one-call#unit-tests.an-ask-without-from-reads-from-the-start
}

private extension TheEndOfAnOutputReadsInOneCallTests {
  /// What each stream writes, and the end it must answer.
  func expectation(_ name: String) -> JSON {
    switch name {
    case "short": ["written": "abc", "text": "abc", "offset": 0, "state": "available"]
    case "empty": ["written": "", "text": "", "offset": 0, "state": "empty"]
    case "trimmed": ["written": "0123456789", "text": "6789", "offset": 6, "state": "truncated"]
    default: ["written": "0123456789", "text": "", "offset": 0, "state": "purged"]
    }
  }

  func outputTool(_ daemon: any DaemonCalling) throws -> any ToolHandling {
    try #require(writeTools(daemon: daemon, session: "s").first { $0.name == "dispatch_output" })
  }

  func readEnd(
    maxBytes: Int64,
    ceilings: OutputCeilings = .none,
    arrange: (WriteToolsRig, Record) async throws -> Void,
  ) async throws -> JSON {
    let rig = try await WriteToolsRig.open(ceilings: ceilings)
    let record = ToolsRig.record
    try await rig.stage.records.create(record)
    try await arrange(rig, record)
    let result = try await outputTool(rig.client).call(arguments: [
      "id": .string(ToolsRig.id),
      "source": "stdout",
      "view": "text",
      "from": "end",
      "max_bytes": .integer(maxBytes),
    ])
    await rig.close()
    #expect(result.value["isError"] == false, "\(result.value["content"])")
    return result.value["structuredContent"]
  }
}
