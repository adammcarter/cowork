//: @use-case:tools.discovery.every_tool_carries_an_icon_or_none_does
import CoworkConfig
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite("tools.discovery.every_tool_carries_an_icon_or_none_does")
struct EveryToolCarriesAnIconOrNoneDoesTests {
  @Test func `every tool cowork serves carries exactly one icon`() throws {
    for tool in try Self.everyTool() {
      let icons = try #require(tool.schema["icons"].array, "\(tool.name) carries no icon")
      #expect(icons.count == 1, "\(tool.name) carries \(icons.count) icons")
      let icon = icons[0]
      let source = try #require(icon["src"].string)
      #expect(source.hasPrefix("data:image/svg+xml;base64,"), "\(tool.name) is not inline")
      #expect(icon["mimeType"] == "image/svg+xml")
      #expect(icon["sizes"] == .array(["any"]))
      let encoded = String(source.dropFirst("data:image/svg+xml;base64,".count))
      let decoded = try String(decoding: #require(Data(base64Encoded: encoded)), as: UTF8.self)
      #expect(decoded.hasPrefix("<svg "), "\(tool.name) does not carry an SVG")
      #expect(decoded.hasSuffix("</svg>"))
    }
  }

  @Test func `one drawing per family and no two families share one`() throws {
    var drawings: [String: Set<String>] = [:]
    for tool in try Self.everyTool() {
      let source = try #require(tool.schema["icons"][0]["src"].string)
      drawings[Self.family(of: tool.name), default: []].insert(source)
    }
    #expect(Set(drawings.keys) == ["parent", "child", "utility", "role"])
    for (family, sources) in drawings {
      #expect(sources.count == 1, "\(family) is drawn \(sources.count) ways")
    }
    #expect(Set(drawings.values.flatMap(\.self)).count == 4, "two families share a drawing")
  }

  @Test func `the wire carries the icons`() async throws {
    let rig = ToolsRig()
    let tools = try #require(await rig.request("tools/list")["result"]["tools"].array)
    #expect(!tools.isEmpty)
    for tool in tools {
      #expect(
        tool["icons"][0]["src"].string?.hasPrefix("data:image/svg+xml;base64,") == true,
        "\(tool["name"].string ?? "?") reaches a client with no icon",
      )
    }
    await rig.close()
  }
}

private extension EveryToolCarriesAnIconOrNoneDoesTests {
  /// Everything a client can be shown: the four sets, with a role template
  /// installed so the list is not only core tools.
  static func everyTool() throws -> [any ToolHandling] {
    let daemon = MemoryToolDaemon()
    let role = try RoleTemplate.parse("""
    +++
    name = "review"
    description = "Review a change"
    +++
    Review {task}
    """, project: false)
    return readTools(daemon: daemon, session: "session-one")
      + writeTools(daemon: daemon, session: "session-one")
      + childTools(daemon: daemon, environment: ["COWORK_DISPATCH_ID": ToolsRig.id])
      + roleTools([role], daemon: daemon, session: "session-one")
  }

  /// Which set a name belongs to, spelled out here rather than asked of the
  /// code, so a tool that moves family fails this instead of agreeing with
  /// itself.
  static func family(of name: String) -> String {
    switch name {
    case "dispatch_status", "dispatch_wait", "dispatch_list", "dispatch_tags", "dispatch_start",
         "dispatch_resume", "dispatch_reply", "dispatch_finish", "dispatch_cancel",
         "dispatch_output":
      "parent"
    case "tell_parent", "ask_parent", "finish":
      "child"
    case "backend_list", "backend_models", "backend_prove":
      "utility"
    default:
      "role"
    }
  }
}

//: @use-case:end tools.discovery.every_tool_carries_an_icon_or_none_does
