import CoworkContract
import CoworkDaemon
import CoworkFailures
import CoworkMCP
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkTools

@Suite("tools.session.serves-transcript-resources")
struct ServesTranscriptResourcesTests {
  // @use-case:tools.session.serves-transcript-resources#unit-tests.lists-and-templates
  @Test func `lists and templates`() async {
    let rig = ToolsRig()
    let discovered = await rig.request("server/discover")
    #expect(discovered["result"]["capabilities"]["resources"].object != nil)
    await rig.daemon.setResult(.listed(
      token: "snap",
      records: [ToolsRig.record],
      nextOffset: nil,
      refusals: [],
    ))
    let listing = await rig.request("resources/list")
    #expect(listing["result"]["resources"].array?.count == 2)
    #expect(listing["result"]["resources"][0]["uri"] ==
      .string("cowork://dispatch/" + ToolsRig.id + "/stdout"))
    let template = await rig.request("resources/templates/list")
    #expect(template["result"]["resourceTemplates"][0]["uriTemplate"] ==
      "cowork://dispatch/{id}/{channel}")
    #expect(await rig
      .request("resources/list", params: ["cursor": "forged"])["error"]["code"] == -32602)
    await rig.close()
  }

  // @use-case:end tools.session.serves-transcript-resources#unit-tests.lists-and-templates

  // @use-case:tools.session.serves-transcript-resources#unit-tests.bytes
  @Test(arguments: [Data("hello\n雪".utf8), Data([0, 255, 1]), Data()])
  func bytes(data: Data) async throws {
    let rig = ToolsRig()
    await rig.daemon.setResult(.output(OutputPage(
      bytes: data,
      offset: 3,
      nextOffset: nil,
      droppedBytes: 3,
      sealed: true,
    )))
    let uri = "cowork://dispatch/" + ToolsRig.id + "/stdout"
    let result = await rig.request("resources/read", params: ["uri": .string(uri)])
    let contents = try #require(result["result"]["contents"].array)
    #expect(contents.count == 2)
    #expect(contents[0]["text"].string?.contains("whole: false") == true)
    if let text = String(data: data, encoding: .utf8) {
      #expect(contents[1]["text"] == .string(text))
    } else {
      #expect(contents[1]["blob"] == .string(data.base64EncodedString()))
    }
    #expect(contents[1]["_meta"]["cowork.dev/part"] == "payload")
    #expect(await rig
      .request("resources/read", params: ["uri": "file:///secret"])["error"]["code"] == -32602)
    await rig.daemon.setResult(.failed(LedgerFailure.notFound(ToolsRig.record.id).said))
    #expect(await rig
      .request("resources/read", params: ["uri": .string(uri)])["error"]["code"] == -32002)
    await rig.close()
  }

  // @use-case:end tools.session.serves-transcript-resources#unit-tests.bytes

  // @use-case:tools.session.serves-transcript-resources#unit-tests.real-output-store-serves-bytes
  @Test func `real output store serves bytes`() async throws {
    let rig = try await WriteToolsRig.open()
    let record = ToolsRig.record
    try await rig.stage.records.create(record)
    try await rig.stage.output.create(record.id)
    try await rig.stage.output.append(Data([0, 255, 42]), to: .stderr, of: record.id)
    try await rig.stage.output.seal(record.id)
    let resources = TranscriptResources(daemon: rig.client, session: "s_one")
    let result = try await resources.read(
      uri: .string("cowork://dispatch/" + record.id.value + "/stderr"),
    )
    #expect(result["contents"][1]["blob"] ==
      .string(Data([0, 255, 42]).base64EncodedString()))
    #expect(result["contents"][0]["text"].string?.contains("whole: true") == true)
    await rig.close()
  }
  // @use-case:end tools.session.serves-transcript-resources#unit-tests.real-output-store-serves-bytes
}
