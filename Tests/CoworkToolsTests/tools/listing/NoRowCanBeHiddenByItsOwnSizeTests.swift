import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import Testing
import TestSupport

@Suite("tools.listing.no-row-can-be-hidden-by-its-own-size")
struct NoRowCanBeHiddenByItsOwnSizeTests {
  // @use-case:tools.listing.no-row-can-be-hidden-by-its-own-size#unit-tests.an-enormous-task-is-a-bounded-row-rather-than-a-missing-one
  @Test func `an enormous task is a bounded row rather than a missing one`() async throws {
    // A page budget in front of an unbounded row is not a budget: put a task
    // larger than a whole page in front of one and every available move breaks
    // a promise. The row is frozen with a maximum instead.
    let huge = String(repeating: "brief ", count: 400_000)
    let rig = ToolsRig()
    await rig.daemon.setResult(.listed(
      token: "keyset:next",
      records: [
        Self.record(1, task: huge),
        Self.record(2, task: "small"),
        Self.record(3, task: huge),
      ],
      nextOffset: nil,
      refusals: [],
    ))
    let response = await rig.call("dispatch_list", arguments: ["scope": "global"])
    #expect(response["result"]["isError"] != true)
    let rows = try #require(response["result"]["structuredContent"]["dispatches"].array)
    #expect(rows.count == 3, "a row went missing behind its own size")
    for row in rows {
      #expect(try #require(row["task-display"].string).utf8.count <= 256 + Self.frameBytes)
    }
    // The true length is said plainly beside the preview, and the cut is marked.
    #expect(rows[0]["task-bytes"] == .integer(Int64(huge.utf8.count)))
    #expect(rows[0]["task-truncated"] == true)
    #expect(rows[1]["task-truncated"] == false)
    await rig.close()
  }

  // @use-case:end tools.listing.no-row-can-be-hidden-by-its-own-size#unit-tests.an-enormous-task-is-a-bounded-row-rather-than-a-missing-one

  // @use-case:tools.listing.no-row-can-be-hidden-by-its-own-size#unit-tests.a-platform-limit-backend-and-workspace-still-render-inside-the-row
  @Test func `a platform limit backend and workspace still render inside the row`() async throws {
    let name = String(repeating: "b", count: 4096)
    let path = "/" + (0 ..< 16).map { _ in String(repeating: "d", count: 255) }.joined(
      separator: "/",
    )
    let rig = ToolsRig()
    await rig.daemon.setResult(.listed(
      token: "keyset:next",
      records: [Self.record(1, backend: name, workspace: path)],
      nextOffset: nil,
      refusals: [],
    ))
    let response = await rig.call("dispatch_list", arguments: ["scope": "global"])
    let row = try #require(response["result"]["structuredContent"]["dispatches"].array?.first)
    #expect(try #require(row["backend-display"].string).utf8.count <= 256 + Self.frameBytes)
    #expect(try #require(row["workspace-display"].string).utf8.count <= 256 + Self.frameBytes)
    #expect(row["workspace-truncated"] == true)
    await rig.close()
  }

  // @use-case:end tools.listing.no-row-can-be-hidden-by-its-own-size#unit-tests.a-platform-limit-backend-and-workspace-still-render-inside-the-row

  // @use-case:tools.listing.no-row-can-be-hidden-by-its-own-size#unit-tests.a-damaged-record-is-a-tagged-bounded-row-and-never-a-raw-error
  @Test func `a damaged record is a tagged bounded row and never a raw error`() async throws {
    // A record whose stored state is a two-megabyte invalid value produces a
    // two-megabyte decoder description. The code says the record is damaged
    // and the id says which one; the decoder's words are the system's, and
    // they stay with the daemon.
    let sprawling = "keyNotFound(CodingKeys(stringValue: \""
      + String(repeating: "x", count: 2_000_000) + "\"))"
    let rig = ToolsRig()
    await rig.daemon.setResult(.listed(
      token: "keyset:next",
      records: [Self.record(1)],
      nextOffset: nil,
      refusals: [
        RecordStoreFailure.unreadable(Self.id(2), sprawling).said,
        RecordStoreFailure.notFound(Self.id(3)).said,
      ],
    ))
    let response = await rig.call("dispatch_list", arguments: ["scope": "global"])
    #expect(response["result"]["isError"] != true)
    let content = response["result"]["structuredContent"]
    #expect(content["dispatches"].array?.count == 1)
    let refusals = try #require(content["refusals"].array)
    #expect(refusals.count == 2)
    #expect(refusals[0]["code"] == "unreadable")
    #expect(refusals[0]["id"] == .string(Self.id(2).value))
    #expect(refusals[0]["detail"] == .null)
    #expect(!"\(content)".contains("keyNotFound"), "the decoder's words reached the client")
    #expect(refusals[1]["code"] == "notFound")
    #expect(refusals[1]["detail"] == .null)
    await rig.close()
  }

  // @use-case:end tools.listing.no-row-can-be-hidden-by-its-own-size#unit-tests.a-damaged-record-is-a-tagged-bounded-row-and-never-a-raw-error

  // @use-case:tools.listing.no-row-can-be-hidden-by-its-own-size#unit-tests.a-whole-page-of-oversized-and-damaged-records-stays-under-the-ceiling
  @Test func `a whole page of oversized and damaged records stays under the ceiling`() async throws
  {
    let huge = String(repeating: "\u{1B}", count: 200_000)
    let rig = ToolsRig()
    await rig.daemon.setResult(.listed(
      token: "keyset:next",
      records: (1 ... 60).map { Self.record($0, task: huge, backend: huge, workspace: huge) },
      nextOffset: 60,
      refusals: (61 ... 80).map { RecordStoreFailure.unreadable(Self.id($0), huge).said },
    ))
    let response = await rig.call(
      "dispatch_list",
      arguments: ["scope": "global"],
      within: .seconds(30),
    )
    #expect(
      response["result"]["isError"] != true,
      "the page collapsed into an error that hides every dispatch in it",
    )
    #expect(response["result"]["structuredContent"]["dispatches"].array?.count == 60)
    #expect(response["result"]["structuredContent"]["cursor"] == "keyset:next")
    let encoded = try response["result"].bytes().count
    #expect(encoded < 4 * 1024 * 1024 - 1024)
    await rig.close()
  }
  // @use-case:end tools.listing.no-row-can-be-hidden-by-its-own-size#unit-tests.a-whole-page-of-oversized-and-damaged-records-stays-under-the-ceiling
}

private extension NoRowCanBeHiddenByItsOwnSizeTests {
  static let frameBytes = 6

  static func id(_ number: Int) -> DispatchID {
    DispatchID("d_" + String(format: "%026d", number)) ?? ToolsRig.record.id
  }

  static func record(
    _ number: Int,
    task: String? = nil,
    backend: String = "backend",
    workspace: String? = nil,
  ) -> Record {
    var record = Record(
      id: id(number),
      backend: backend,
      intent: "Read testing",
      origin: ToolsRig.record.origin,
      startedAt: ToolsRig.record.startedAt,
      task: task,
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
