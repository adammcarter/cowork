import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.output.output-pages-daemon-streams")
struct OutputPagesDaemonStreamsTests {
  // @use-case:tools.output.output-pages-daemon-streams#unit-tests.turn-delimiter-reaches-both-views
  @Test(arguments: [
    "text",
    "bytes",
  ])
  func `turn delimiter reaches both views`(_ view: String) async throws {
    let data = Data("READY\nAPPLE".utf8)
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.output(OutputPage(
      bytes: data,
      offset: 0,
      nextOffset: nil,
      droppedBytes: 0,
      sealed: false,
    )))
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "dispatch_output" })
    let result = await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "source": "stdout",
      "view": .string(view),
    ])
    let fields = result.value["structuredContent"]
    #expect(fields["byte-count"] == 11)
    if view == "text" {
      #expect(fields["text"].string == "READY\nAPPLE")
    } else {
      #expect(fields["content"].string.flatMap { Data(base64Encoded: $0) } == data)
    }
  }

  // @use-case:end tools.output.output-pages-daemon-streams#unit-tests.turn-delimiter-reaches-both-views

  // @use-case:tools.output.output-pages-daemon-streams#unit-tests.preserves-bytes
  @Test func `preserves bytes`() async throws {
    let daemon = MemoryToolDaemon()
    let data = Data((0 ..< 256).map(UInt8.init))
    await daemon.setResult(.output(OutputPage(
      bytes: data,
      offset: 0,
      nextOffset: nil,
      droppedBytes: 0,
      sealed: true,
    )))
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "dispatch_output" })
    let result = await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "source": "stdout",
      "max_bytes": 256,
    ])
    #expect(result.value["structuredContent"]["bytes"] == nil)
    #expect(result.value["isError"] == false)
    #expect(result.value["structuredContent"]["content"].string == data.base64EncodedString())
  }

  // @use-case:end tools.output.output-pages-daemon-streams#unit-tests.preserves-bytes

  // @use-case:tools.output.output-pages-daemon-streams#unit-tests.refuses-source
  @Test(arguments: [
    "mirror",
    "unknown",
  ]) func `refuses source`(source: String) async throws {
    let daemon = MemoryToolDaemon()
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "dispatch_output" })
    #expect(await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "source": .string(source),
    ])
    .value["isError"] == true)
    #expect(await daemon.recordedAsks.isEmpty)
  }

  // @use-case:end tools.output.output-pages-daemon-streams#unit-tests.refuses-source

  // @use-case:tools.output.output-pages-daemon-streams#unit-tests.live-sealed-and-query-bound-pages
  @Test func `live sealed and query bound pages`() async throws {
    let rig = try await WriteToolsRig.open()
    let record = ToolsRig.record
    try await rig.stage.records.create(record)
    try await rig.stage.output.append(Data("abcdef".utf8), to: .stdout, of: record.id)
    let tool = try #require(writeTools(daemon: rig.client, session: "s")
      .first { $0.name == "dispatch_output" })
    let first = await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "source": "stdout",
      "max_bytes": 3,
    ])
    #expect(first.value["structuredContent"]["content"] == "YWJj")
    #expect(first.value["structuredContent"]["sealed"] == false)
    let cursor = try #require(first.value["structuredContent"]["cursor"].string)
    #expect(await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "source": "stderr",
      "cursor": .string(cursor),
    ]).value["isError"] == true)
    try await rig.stage.output.seal(record.id)
    let last = await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "source": "stdout",
      "cursor": .string(cursor),
    ])
    #expect(last.value["structuredContent"]["content"] == "ZGVm")
    #expect(last.value["structuredContent"]["cursor"] == nil)
    #expect(last.value["structuredContent"]["sealed"] == true)
    await rig.close()
  }

  // @use-case:end tools.output.output-pages-daemon-streams#unit-tests.live-sealed-and-query-bound-pages

  // @use-case:tools.output.output-pages-daemon-streams#unit-tests.oversized-wire-answer-becomes-named-fault
  @Test func `oversized wire answer becomes named fault`() throws {
    let page = OutputPage(
      bytes: Data(repeating: 65, count: 4 * 1024 * 1024),
      offset: 0,
      nextOffset: nil,
      droppedBytes: 0,
      sealed: true,
    )
    let encoded = try WireCoder().encode(SessionAnswer(request: "large", result: .output(page)))
    #expect(encoded.count < 1024)
    let decoded = try WireCoder().decode(
      SessionAnswer.self,
      from: String(decoding: encoded, as: UTF8.self),
    )
    guard case let .failed(said) = decoded.result, said.word == .fault("answer.too_large") else {
      Issue.record("oversized output escaped")
      return
    }
  }

  // @use-case:end tools.output.output-pages-daemon-streams#unit-tests.oversized-wire-answer-becomes-named-fault

  // @use-case:tools.output.output-pages-daemon-streams#unit-tests.invalid-page-limits
  @Test(arguments: [JSON.integer(0), .integer(-1), .integer(1_048_577), .number(1.5), .bool(true)])
  func `invalid page limits`(limit: JSON) async throws {
    let daemon = MemoryToolDaemon()
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "dispatch_output" })
    #expect(await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "source": "stdout",
      "max_bytes": limit,
    ]).value["isError"] == true)
    #expect(await daemon.recordedAsks.isEmpty)
  }

  // @use-case:end tools.output.output-pages-daemon-streams#unit-tests.invalid-page-limits

  // @use-case:tools.output.output-pages-daemon-streams#unit-tests.cursors-evict-and-cannot-transfer
  @Test(.soak) func `cursors evict and cannot transfer`() async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.output(OutputPage(
      bytes: Data([65]),
      offset: 0,
      nextOffset: 1,
      droppedBytes: 0,
      sealed: false,
    )))
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "dispatch_output" })
    let args: JSON = [
      "id": .string(ToolsRig.id),
      "source": "stdout",
    ]
    let first = await tool.call(arguments: args)
    let cursor = try #require(first.value["structuredContent"]["cursor"].string)
    for _ in 0 ..< 128 {
      _ = await tool.call(arguments: args)
    }
    #expect(await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "source": "stdout",
      "cursor": .string(cursor),
    ]).value["isError"] == true)
    let other = try #require(writeTools(daemon: daemon, session: "other")
      .first { $0.name == "dispatch_output" })
    #expect(await other.call(arguments: [
      "id": .string(ToolsRig.id),
      "source": "stdout",
      "cursor": .string(cursor),
    ]).value["isError"] == true)
  }

  // @use-case:end tools.output.output-pages-daemon-streams#unit-tests.cursors-evict-and-cannot-transfer

  // @use-case:tools.output.output-pages-daemon-streams#unit-tests.trimmed-live-cursor-is-refused
  @Test func `trimmed live cursor is refused`() async throws {
    let memory = MemoryRecordStore()
    let stage = try DaemonStage(over: memory)
    let output = try MemoryOutputStore(
      records: memory,
      ceilings: OutputCeilings(liveBytesPerSource: 3),
    )
    let rig = DaemonRig(stage: stage, output: output)
    let (running, _) = rig.start()
    let session = await rig.attach()
    try await stage.records.create(ToolsRig.record)
    try await output.append(Data("abcde".utf8), to: .stdout, of: ToolsRig.record.id)
    await session.ask(.output(
      request: "trimmed",
      id: ToolsRig.record.id,
      stream: .stdout,
      offset: 0,
      limit: 3,
    ))
    let trimmed = await session.answer(for: "trimmed")
    guard case let .failed(said)? = trimmed?.result else { Issue.record("lost bytes hidden")
      await rig.stop(running)
      return
    }
    #expect(said.word == .refused("cursor.invalid"))
    #expect(await rig.failures.lines.contains { $0.contains("output was trimmed") })
    await session.ask(.output(
      request: "fresh",
      id: ToolsRig.record.id,
      stream: .stdout,
      offset: nil,
      limit: 3,
    ))
    let fresh = await session.answer(for: "fresh")
    guard case let .output(page)? = fresh?.result else { Issue.record("missing retained stream")
      await rig.stop(running)
      return
    }
    #expect(page.bytes == Data("cde".utf8))
    #expect(page.droppedBytes == 2)
    #expect(page.offset == 2)
    await session.hangUp()
    await rig.stop(running)
  }

  // @use-case:end tools.output.output-pages-daemon-streams#unit-tests.trimmed-live-cursor-is-refused

  // @use-case:tools.output.output-pages-daemon-streams#unit-tests.legacy-payload-fields-remain-exact
  @Test func `legacy payload fields remain exact`() async throws {
    let daemon = MemoryToolDaemon()
    let bytes = Data(repeating: 65, count: 512)
    await daemon.setResult(.output(OutputPage(
      bytes: bytes, offset: 0, nextOffset: nil, droppedBytes: 0, sealed: true,
    )))
    let tool = try #require(writeTools(daemon: daemon, session: "s").first {
      $0.name == "dispatch_output"
    })
    let result = await tool.call(arguments: ["id": .string(ToolsRig.id), "source": "stdout"])
    #expect(result.value["structuredContent"]["content"] == .string(bytes.base64EncodedString()))
    #expect(result.value["structuredContent"]["content-encoding"] == "base64")
    #expect(result.value["structuredContent"]["state"] == "available")
  }
  // @use-case:end tools.output.output-pages-daemon-streams#unit-tests.legacy-payload-fields-remain-exact
}
