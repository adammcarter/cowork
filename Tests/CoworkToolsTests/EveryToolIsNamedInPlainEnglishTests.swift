import CoworkConfig
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

/// A person choosing between fifteen tools reads a list, and `dispatch_tags`
/// beside `dispatch_output` beside `dispatch_finish` is a list of near-identical
/// nouns. MCP carries `annotations.title` for the name somebody would say out
/// loud, and a host that has one shows it instead of the wire name — so a tool
/// without one is displayed as its identifier by default, which is nobody's
/// decision.
struct EveryToolIsNamedInPlainEnglishTests {
  /// The wire name stays the identifier a caller writes. The title is for the
  /// person reading, so a title that merely repeats the identifier has not
  /// done the job this field exists for.
  @Test func `every core tool carries a title that is not its wire name`() throws {
    for tool in try Self.coreTools() {
      let title = try #require(
        tool.schema["annotations"]["title"].string,
        "\(tool.name) reaches a client with no title",
      )
      #expect(title != tool.name, "\(tool.name)'s title is just its wire name")
      #expect(!title.contains("_"), "\(tool.name)'s title reads as an identifier: \(title)")
      #expect(title.first?.isUppercase == true, "\(tool.name)'s title does not start a sentence")
    }
  }

  /// Two tools sharing a title is worse than neither having one: the list
  /// stops distinguishing the things it exists to distinguish.
  @Test func `no two tools share a title`() throws {
    var byTitle: [String: [String]] = [:]
    for tool in try Self.coreTools() {
      guard let title = tool.schema["annotations"]["title"].string else { continue }
      byTitle[title, default: []].append(tool.name)
    }
    for (title, names) in byTitle where names.count > 1 {
      Issue.record("\(names.joined(separator: " and ")) both claim \(title)")
    }
  }

  /// A role borrows `dispatch_start`'s whole schema, so without this it also
  /// borrows its title: every role in a client's list would read "Send work to
  /// a worker", and they would all collide with one another. A template
  /// already carries the words whoever wrote it chose.
  @Test func `a role tool is titled by its own template`() throws {
    let role = try Self.roleTool()
    #expect(role.schema["annotations"]["title"].string == "Review a change")
    #expect(role.schema["annotations"]["title"].string != "Send work to a worker")
  }

  @Test func `the wire carries the titles`() async throws {
    let rig = ToolsRig()
    let tools = try #require(await rig.request("tools/list")["result"]["tools"].array)
    #expect(!tools.isEmpty)
    for tool in tools {
      let name = tool["name"].string ?? "?"
      #expect(
        tool["annotations"]["title"].string?.isEmpty == false,
        "\(name) reaches a client with no title",
      )
    }
    await rig.close()
  }
}

private extension EveryToolIsNamedInPlainEnglishTests {
  /// Everything cowork itself defines: the tools a caller gets, and the three
  /// a worker gets. Role tools come from a template and are asked for
  /// separately.
  static func coreTools() throws -> [any ToolHandling] {
    let daemon = MemoryToolDaemon()
    return readTools(daemon: daemon, session: "session-one")
      + writeTools(daemon: daemon, session: "session-one")
      + childTools(daemon: daemon, environment: ["COWORK_DISPATCH_ID": ToolsRig.id])
  }

  static func roleTool() throws -> any ToolHandling {
    let role = try RoleTemplate.parse("""
    +++
    name = "review"
    description = "Review a change"
    +++
    Review {task}
    """, project: false)
    let tools = roleTools([role], daemon: MemoryToolDaemon(), session: "session-one")
    return try #require(tools.first)
  }
}
