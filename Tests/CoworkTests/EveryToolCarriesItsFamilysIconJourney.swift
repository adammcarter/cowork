//: @use-case:protocol.every_tool_carries_an_icon_or_none_does
import Foundation
import Testing

/// THE FAMILIES, DRAWN.
///
/// The tool names already carry the grouping — `dispatch_*` for one piece of
/// work, `backend_*` for what can do the work — and an icon is that same job one
/// field along. So there are two icons and not thirteen: an icon per tool would
/// be decoration, and the thing a person scanning a list actually needs is to
/// see the two jobs.
///
/// **A half-populated list is worse than an empty one**, because a client
/// renders what it is given and a tool with no icon reads as the odd one out
/// rather than as the one nobody drew. Role tools are in the same list and get
/// the dispatch icon: a role is one ordinary dispatch from a template, and the
/// picture should say so.
///
/// **Nothing binary ships.** `Icon.src` takes a URI, and cowork's is a `data:`
/// URI carrying an SVG written in this repository's own source — so the whole
/// icon is text in a file somebody can read, and there is no image asset, no
/// network fetch and no second place for it to drift out of step with the tool
/// it names.
@Suite
struct EveryToolCarriesItsFamilysIconJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A role file in the directory beside the configuration, so the list under
    /// test is not only core tools. Without one this journey could not tell a
    /// build that draws every core tool from one that draws every tool.
    private func role() throws {
        let directory = URL(fileURLWithPath: stage.path("roles"))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try """
        name = "iconed"
        description = "A role, so the tool list is not only core tools."

        [[slot]]
        name = "brief"
        description = "Anything at all."
        ---
        {brief}
        """.write(to: directory.appendingPathComponent("iconed.role"), atomically: true,
                  encoding: .utf8)
    }

    private func tools() throws -> [[String: Any]] {
        try role()
        let environment = try stage.configured(stage.backend(
            "present", running: try stage.script("present", "exit 0")))
        let listed = try ask([.initialize, .initialized,
                              .request(id: 2, method: "tools/list")],
                             environment: environment)[2] ?? [:]
        return listed["tools"] as? [[String: Any]] ?? []
    }

    /// The one icon a tool carries, or `nil` for a tool carrying none or several.
    private func icon(of tool: [String: Any]) -> [String: Any]? {
        let icons = tool["icons"] as? [[String: Any]] ?? []
        return icons.count == 1 ? icons[0] : nil
    }

    private func source(of tool: [String: Any]) -> String? {
        icon(of: tool)?["src"] as? String
    }

    @Test func `every tool in the list carries exactly one icon`() throws {
        #expect(canaryIsAbsent)
        let tools = try self.tools()

        #expect(tools.count > 13, """
        the role was not served, so "every tool" below means "every core tool" and this \
        journey cannot see a build that draws only the ones it knows about. \
        \(tools.compactMap { $0["name"] as? String })
        """)
        let bare = tools.filter { icon(of: $0) == nil }.compactMap { $0["name"] as? String }
        #expect(bare.isEmpty, """
        these tools carry no icon, or carry more than one. A client renders what it is \
        given, so a tool with nothing beside it reads as the odd one out rather than as the \
        one nobody drew — which is why a half-populated list is worse than an empty one: \
        \(bare.sorted())
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `the icon says which family the tool belongs to`() throws {
        #expect(canaryIsAbsent)
        let tools = try self.tools()
        var byFamily: [String: Set<String>] = [:]
        for tool in tools {
            guard let name = tool["name"] as? String, let source = source(of: tool) else { continue }
            byFamily[name.hasPrefix("backend_") ? "backend" : "dispatch", default: []]
                .insert(source)
        }

        #expect(byFamily["dispatch"]?.count == 1, """
        the work tools do not share one picture, so the grouping the names carry is not the \
        grouping the icons carry: \(byFamily["dispatch"]?.count ?? 0) distinct sources
        """)
        #expect(byFamily["backend"]?.count == 1, """
        and neither do the backend tools: \(byFamily["backend"]?.count ?? 0) distinct sources
        """)
        #expect(byFamily["dispatch"] != byFamily["backend"], """
        the two families are drawn the same, which is an icon that says nothing — the whole \
        point is that a person scanning a list sees two jobs rather than thirteen unrelated \
        words.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a role tool is drawn as the dispatch it is`() throws {
        #expect(canaryIsAbsent)
        let tools = try self.tools()
        let role = try #require(tools.first { ($0["name"] as? String) == "role_iconed" },
                                "the role tool was not served at all")
        let start = try #require(tools.first { ($0["name"] as? String) == "dispatch_start" })

        let drawn = try #require(source(of: start), "dispatch_start carries no icon at all")
        #expect(source(of: role) == drawn, """
        a role is one ordinary dispatch from a named template, and the picture should say \
        so rather than inventing a third family for something that is not one.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `the icon is text this repository carries, and fetches nothing`() throws {
        #expect(canaryIsAbsent)
        let tools = try self.tools()
        let start = try #require(tools.first { ($0["name"] as? String) == "dispatch_start" })
        let icon = try #require(self.icon(of: start))
        let source = try #require(icon["src"] as? String)

        #expect(icon["mimeType"] as? String == "image/svg+xml", """
        the source URI carries no extension, so a client with no MIME type has to sniff — \
        which is the case the field exists for: \(icon)
        """)
        #expect(source.hasPrefix("data:image/svg+xml;base64,"), """
        the icon is served inline. A URL would be an image cowork does not have, fetched \
        from a host cowork does not control, on a client that may have no network at all: \
        \(source.prefix(80))
        """)
        let drawing = String(decoding: Data(
            base64Encoded: String(source.dropFirst("data:image/svg+xml;base64,".count))) ?? Data(),
            as: UTF8.self)
        #expect(drawing.hasPrefix("<svg"), "the data URI does not decode to an SVG: \(drawing)")
        #expect(!drawing.lowercased().contains("<script"), """
        an SVG can carry executable JavaScript, and the specification says so in as many \
        words. Cowork's carries none: \(drawing)
        """)
        // The SVG namespace is a URI and is never fetched — it is an
        // identifier, and a standalone `data:` SVG will not render without it.
        // Everything else that could name a remote asset is what this refuses.
        let borrowed = ["href", "<image", "<use", "url(http", "@import", "<foreignobject"]
        for form in borrowed {
            #expect(!drawing.lowercased().contains(form), """
            the icon references something off the page (`\(form)`). An inline drawing that \
            fetched a remote asset would be the network dependency the data URI exists to \
            avoid: \(drawing)
            """)
        }
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end protocol.every_tool_carries_an_icon_or_none_does
