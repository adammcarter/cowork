import CoworkConfig
import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("tools.status.status-reports-durable-and-conversation-facts")
struct StatusReportsDurableAndConversationFactsTests {
  // @use-case:tools.status.status-reports-durable-and-conversation-facts#unit-tests.status-distinguishes-retained-removed-and-absent-homes
  @Test func `status distinguishes retained removed and absent homes`() async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    var record = ToolsRig.record
    record.launchFacts = LaunchFacts(backendFingerprint: "f", workers: "detached")
    try await records.create(record)
    let homes = isolatedHomes(root: root.url)
    _ = try await homes.prepare(Isolation(variable: "HOME_FOR_TEST", seed: ""), for: record.id)
    let home = try #require(await homes.lease(for: record.id))
    let rig = ToolsRig()
    for expected in [
      "absent",
      "retained",
      "removed",
    ] {
      record.launchFacts?.isolatedHome = expected == "absent" ? nil : home
      if expected == "removed" {
        try await homes.reclaim(home)
      }
      await rig.daemon.setResult(.status(record))
      let result = await rig.call("dispatch_status", arguments: ["id": .string(record.id.value)])
      #expect(result["result"]["structuredContent"]["isolated-home"] == .string(expected))
    }
    await rig.close()
  }

  // @use-case:end tools.status.status-reports-durable-and-conversation-facts#unit-tests.status-distinguishes-retained-removed-and-absent-homes

  // @use-case:tools.status.status-reports-durable-and-conversation-facts#unit-tests.a-record-serves-its-transcript-however-it-was-attached
  /// What is KEPT is the transcript however the worker was attached, so both
  /// say so. The row's rule chose the answer on every path, an explicitly
  /// detached worker's kept stream being read through it once the worker
  /// ends, so every path names it.
  @Test func `a record serves its transcript however it was attached`() async {
    let rig = ToolsRig()
    for (workers, provenance, extractor) in [
      ("detached", AttachmentProvenance.explicit, JSON.string("stream_json_result")),
      ("detached", .resolvedDefault, .string("stream_json_result")),
      ("attached", .explicit, .string("stream_json_result")),
      ("attached", .resolvedDefault, .string("stream_json_result")),
    ] {
      var record = ToolsRig.record
      record.outputRule = "stream_json_result"
      record.launchFacts = LaunchFacts(
        backendFingerprint: "f",
        workers: workers,
        attachmentProvenance: provenance,
      )
      await rig.daemon.setResult(.status(record))
      let result = await rig.call("dispatch_status", arguments: ["id": .string(record.id.value)])
      let content = result["result"]["structuredContent"]
      let where_ = "\(workers)/\(provenance)"
      #expect(content["served"] == "transcript", "\(where_)")
      #expect(content["extractor"] == extractor, "\(where_)")
    }
    await rig.close()
  }

  // @use-case:end tools.status.status-reports-durable-and-conversation-facts#unit-tests.a-record-serves-its-transcript-however-it-was-attached

  // @use-case:tools.status.status-reports-durable-and-conversation-facts#unit-tests.record-and-conversation-are-read-without-showed
  @Test func `record and conversation are read without showed`() async {
    let rig = ToolsRig()
    let result = await rig.call("dispatch_status", arguments: ["id": JSON.string(ToolsRig.id)])
    #expect(result["result"]["isError"] != true)
    #expect(result["result"]["structuredContent"]["id"] == JSON.string(ToolsRig.id))
    #expect(result["result"]["structuredContent"]["state"] == "running")
    #expect(result["result"]["structuredContent"]["conversation"]["turn"] == 3)
    #expect(result["result"]["structuredContent"]["conversation"]["unread-messages"] == 1)
    #expect(result["result"]["structuredContent"]["intent-display"] ==
      "\u{2068}Read testing\u{2069}")
    #expect(result["result"]["structuredContent"]["conversation"]["questions"].array?.count == 1)
    // The standing ask is the configuration note's; it reads nothing of the dispatch.
    #expect(await rig.daemon.askNames == ["status", "conversationStatus", "configurationStanding"])
    await rig.close()
  }

  // @use-case:end tools.status.status-reports-durable-and-conversation-facts#unit-tests.record-and-conversation-are-read-without-showed

  // @use-case:tools.status.status-reports-durable-and-conversation-facts#unit-tests.invalid-and-missing-are-refused
  @Test func `invalid and missing are refused`() async {
    let rig = ToolsRig()
    #expect(await rig
      .call("dispatch_status", arguments: ["id": "../bad"])["result"]["isError"] == true)
    await rig.daemon.setResult(.failed(LedgerFailure.notFound(ToolsRig.record.id).said))
    #expect(await rig
      .call(
        "dispatch_status",
        arguments: ["id": JSON.string(ToolsRig.id)],
      )["result"]["content"][0]["text"].string?
      .contains("refused:") == true)
    await rig.close()
  }

  // @use-case:end tools.status.status-reports-durable-and-conversation-facts#unit-tests.invalid-and-missing-are-refused

  // @use-case:tools.status.status-reports-durable-and-conversation-facts#unit-tests.status-reports-the-declared-posture-the-requested-one-and-the-standing-route
  @Test func `status reports the declared posture, the requested one and the standing route`(
  ) async {
    let rig = ToolsRig()
    var record = ToolsRig.record
    record.launchFacts = LaunchFacts(
      backendFingerprint: "f",
      workers: "detached",
      approvalDeclared: "bypass",
      approvalRequested: "bypass",
      standingRule: "carrier",
    )
    await rig.daemon.setResult(.status(record))
    let fields = await rig
      .call("dispatch_status", arguments: ["id": .string(ToolsRig.id)])["result"]
    #expect(fields["structuredContent"]["approval-declared"] == "bypass")
    #expect(fields["structuredContent"]["approval-requested"] == "bypass")
    #expect(fields["structuredContent"]["standing-rule"] == "carrier")
    await rig.close()
  }

  // @use-case:end tools.status.status-reports-durable-and-conversation-facts#unit-tests.status-reports-the-declared-posture-the-requested-one-and-the-standing-route

  // @use-case:tools.status.status-reports-durable-and-conversation-facts#unit-tests.a-dispatch-that-asked-for-nothing-reports-a-declared-posture-and-no-request
  @Test func `a dispatch that asked for nothing reports a declared posture and no request`(
  ) async {
    let rig = ToolsRig()
    var record = ToolsRig.record
    record.launchFacts = LaunchFacts(
      backendFingerprint: "f", workers: "detached", approvalDeclared: "auto", standingRule: "task",
    )
    await rig.daemon.setResult(.status(record))
    let fields = await rig
      .call("dispatch_status", arguments: ["id": .string(ToolsRig.id)])["result"]
    #expect(fields["structuredContent"]["approval-declared"] == "auto")
    #expect(fields["structuredContent"]["approval-requested"] == .null)
    #expect(fields["structuredContent"]["standing-rule"] == "task")
    await rig.close()
  }

  // @use-case:end tools.status.status-reports-durable-and-conversation-facts#unit-tests.a-dispatch-that-asked-for-nothing-reports-a-declared-posture-and-no-request

  // @use-case:tools.status.status-reports-durable-and-conversation-facts#unit-tests.a-denial-is-one-of-the-conversation-messages-a-caller-reads-back
  @Test func `a denial is one of the conversation messages a caller reads back`() async {
    let rig = ToolsRig()
    let fields = await rig
      .call("dispatch_status", arguments: ["id": .string(ToolsRig.id)])["result"]
    let messages = fields["structuredContent"]["conversation"]["messages"].array ?? []
    #expect(messages.allSatisfy { $0["kind"].string != nil && $0["text"].string != nil })
  }

  // @use-case:end tools.status.status-reports-durable-and-conversation-facts#unit-tests.a-denial-is-one-of-the-conversation-messages-a-caller-reads-back

  // @use-case:tools.status.status-reports-durable-and-conversation-facts#unit-tests.ended-records-do-not-invite-replies-to-old-questions
  @Test func `ended records do not invite replies to old questions`() async {
    let rig = ToolsRig()
    var record = ToolsRig.record
    record.ending = Ending(state: .succeeded, at: record.startedAt, exitStatus: 0)
    record.completion = Completion(at: record.startedAt, processObserved: true)
    await rig.daemon.setResult(.status(record))
    let result = await rig.call("dispatch_status", arguments: ["id": .string(ToolsRig.id)])
    #expect(result["result"]["structuredContent"]["completed"] == true)
    #expect(result["result"]["structuredContent"]["state"] == "succeeded")
    #expect(result["result"]["structuredContent"]["conversation"]["expected_turn_id"] == nil)
    #expect(result["result"]["structuredContent"]["conversation"]["question"] == nil)
    await rig.close()
  }
  // @use-case:end tools.status.status-reports-durable-and-conversation-facts#unit-tests.ended-records-do-not-invite-replies-to-old-questions
}
