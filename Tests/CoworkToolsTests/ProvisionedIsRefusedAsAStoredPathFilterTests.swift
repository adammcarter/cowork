//: @use-case:registry.ledger.provisioned_is_refused_as_a_stored_path_filter
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import Testing
import TestSupport

@Suite("registry.ledger.provisioned_is_refused_as_a_stored_path_filter")
struct ProvisionedIsRefusedAsAStoredPathFilterTests {
  @Test(arguments: ["session", "global"])
  func `the reserved dispatch token is refused as a workspace filter`(scope: String) async {
    let rig = ToolsRig()
    let reply = await rig.call(
      "dispatch_list",
      arguments: ["scope": .string(scope), "workspace": "provisioned"],
    )
    #expect(reply["result"]["isError"] == true)
    #expect(Self.text(reply).contains("provisioned"))
    #expect(Self.text(reply).contains("workspace"))
    #expect(await rig.daemon.askNames.isEmpty)
    await rig.close()
  }

  @Test func `the three filter shapes that do exist are untouched`() async {
    let rig = ToolsRig()
    _ = await rig.call("dispatch_list", arguments: ["scope": "global"])
    _ = await rig.call("dispatch_list", arguments: ["scope": "global", "workspace": .null])
    _ = await rig.call("dispatch_list", arguments: ["scope": "global", "workspace": "/w"])
    let filters = await rig.daemon.filters
    #expect(filters.count == 3)
    #expect(Self.shape(filters.first) == "unrestricted")
    #expect(Self.shape(filters.dropFirst().first) == "absent")
    #expect(Self.shape(filters.last) == "exact:/w")
    await rig.close()
  }

  @Test(arguments: ["/tmp/provisioned", "Provisioned", "provisioned "])
  func `only the exact reserved spelling is refused`(path: String) async {
    let rig = ToolsRig()
    let reply = await rig.call(
      "dispatch_list",
      arguments: ["scope": "global", "workspace": .string(path)],
    )
    #expect(reply["result"]["isError"] == false)
    #expect(await rig.daemon.filters.count == 1)
    #expect(await Self.shape(rig.daemon.filters.first) == "exact:" + path)
    await rig.close()
  }
}

private extension ProvisionedIsRefusedAsAStoredPathFilterTests {
  static func text(_ reply: JSON) -> String {
    reply["result"]["content"].array?.compactMap { $0["text"].string }.joined() ?? ""
  }

  /// The filter's workspace branch, as one readable word.
  static func shape(_ filter: LedgerFilter?) -> String {
    guard let filter else { return "missing" }
    return switch filter.workspace {
    case nil: "unrestricted"
    case .some(.none): "absent"
    case let .some(.exact(path)): "exact:" + path
    }
  }
}

//: @use-case:end registry.ledger.provisioned_is_refused_as_a_stored_path_filter
