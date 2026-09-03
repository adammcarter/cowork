import Foundation
import Testing

/// A tool list a PERSON can scan.
///
/// MCP carries a machine `name` and a human `title`, and cowork carried only
/// the name — so a client rendering the human one printed `dispatch_start` and
/// a reader got thirteen identifiers where a neighbouring server showed
/// sentences. The badges beside them are the annotation hints, which cowork
/// also never set: nothing said which entries only look and which start a
/// program.
///
/// Every claim below is checked against the SERVED list rather than the
/// registry, because a title the registry holds and the transport drops is the
/// same nothing a reader had before.
@Suite
struct EveryToolReadsAsASentenceJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func listed() throws -> [[String: Any]] {
        let script = try stage.script("present", "exit 0")
        let environment = try stage.configured(stage.backend("present", running: script))
        let answer = try ask([.initialize, .initialized,
                              .request(id: 2, method: "tools/list")],
                             environment: environment)[2] ?? [:]
        return (answer["tools"] as? [[String: Any]]) ?? []
    }

    private func annotation(_ key: String, of tool: [String: Any]) -> Bool? {
        (tool["annotations"] as? [String: Any])?[key] as? Bool
    }

    @Test func `every tool carries a title, and it is not the name back again`() throws {
        let tools = try listed()
        #expect(!tools.isEmpty, "the server served no tools at all")

        for tool in tools {
            let name = (tool["name"] as? String) ?? ""
            let title = tool["title"] as? String

            #expect(title?.isEmpty == false, """
                `\(name)` has no title, so a client rendering the human one has only the \
                identifier to print — which is the whole defect this pins.
                """)
            guard let title else { continue }
            #expect(title != name, "`\(name)`'s title is its own name")
            #expect(!title.contains("_"), """
                `\(name)`'s title still reads as an identifier rather than as words a person \
                would say: \(title)
                """)
            #expect(title.first?.isUppercase == true, "\(title)")
        }
    }

    /// Two tools claiming the same sentence is the confusion the names were
    /// grouped to remove, arriving one field along.
    @Test func `no two tools claim the same title`() throws {
        let titles = try listed().compactMap { $0["title"] as? String }
        #expect(Set(titles).count == titles.count, "\(titles.sorted())")
    }

    /// The hints are a HINT in the spec and a badge in a client. What matters
    /// here is that they are stated at all, and that the two that must not
    /// disagree do not.
    @Test func `every tool says whether it only reads and whether it reaches outside`() throws {
        for tool in try listed() {
            let name = (tool["name"] as? String) ?? ""
            #expect(annotation("readOnlyHint", of: tool) != nil, "`\(name)` says nothing")
            #expect(annotation("openWorldHint", of: tool) != nil, "`\(name)` says nothing")
        }
    }

    /// The observing tools read cowork's own records and nothing else. A build
    /// that marked one of these as reaching outside would be telling a reader
    /// that asking how a worker is doing might start something.
    @Test(arguments: ["dispatch_status", "dispatch_wait", "dispatch_output",
                      "dispatch_list", "dispatch_tags"])
    func `an observing tool only reads, and stays inside`(_ name: String) throws {
        let tool = try #require(try listed().first { ($0["name"] as? String) == name })

        #expect(annotation("readOnlyHint", of: tool) == true, "`\(name)`")
        #expect(annotation("openWorldHint", of: tool) == false, "`\(name)`")
        #expect(annotation("destructiveHint", of: tool) == false, "`\(name)`")
    }

    /// Read-only AND open-world, which is not a contradiction: each contacts an
    /// endpoint or runs a program to find out what it offers, and changes
    /// nothing at either end.
    @Test(arguments: ["backend_list", "backend_models"])
    func `an asking tool reads, and reaches outside to do it`(_ name: String) throws {
        let tool = try #require(try listed().first { ($0["name"] as? String) == name })

        #expect(annotation("readOnlyHint", of: tool) == true, "`\(name)`")
        #expect(annotation("openWorldHint", of: tool) == true, "`\(name)`")
    }

    /// Every tool that starts, steers or ends work says it is not read-only,
    /// which is what stops a client treating a spawn as a look.
    @Test(arguments: ["dispatch_start", "dispatch_resume", "dispatch_reply",
                      "dispatch_finish", "dispatch_cancel", "backend_prove"])
    func `a tool that acts says so`(_ name: String) throws {
        let tool = try #require(try listed().first { ($0["name"] as? String) == name })

        #expect(annotation("readOnlyHint", of: tool) == false, "`\(name)`")
        #expect(annotation("openWorldHint", of: tool) == true, "`\(name)`")
    }

    /// **Exactly one.** Stopping a running worker loses whatever it had not
    /// finished. Ending a conversation whose turn already closed destroys
    /// nothing, and marking it destructive would teach a caller to fear the
    /// ordinary way to close a session.
    @Test func `only stopping a worker is marked destructive`() throws {
        let destructive = try listed()
            .filter { annotation("destructiveHint", of: $0) == true }
            .compactMap { $0["name"] as? String }

        #expect(destructive == ["dispatch_cancel"], "\(destructive.sorted())")
    }
}
