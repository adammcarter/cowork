import Testing
@testable import CoworkKit

/// THE SAFETY NET FOR THE AGENT THAT NEVER STARTED A MONITOR.
///
/// A worker that says something, or stops on a question, is invisible to a
/// parent that does not happen to call `dispatch_status` on that exact dispatch.
/// The monitor is a channel an agent has to choose to watch; this is the one it
/// cannot help reading, because it is the first line of the answer to whatever
/// it did call.
///
/// Every row here is about the line's SHAPE. What it means for a real session is
/// the journey's; what may never appear in it is this file's, because a nudge
/// carrying a worker's own text would put unescaped prose in the one position a
/// reader treats as cowork speaking.
@Suite struct EveryReplyCarriesTheWaitingNudgeTests {
    private func row(_ id: String, unread: Int = 0, asking: Bool = false) -> WorkerNudge.Row {
        WorkerNudge.Row(id: DispatchID(value: id), unread: unread, asking: asking)
    }

    /// NOTHING OUTSTANDING IS NOTHING SAID. A line on every reply whether or not
    /// there is anything to say is a line an agent learns to skip — and then the
    /// one that matters is skipped with it.
    @Test func `a session with nothing outstanding says nothing at all`() {
        let quiet = WorkerNudge(rows: [])
        #expect(quiet.isSilent)
        #expect(quiet.line == nil)
        #expect(quiet.entries.isEmpty)
    }

    @Test func `a worker stopped on a question is named first, with its id`() {
        let nudge = WorkerNudge(rows: [row("d_abc", asking: true)])
        let line = try! #require(nudge.line)
        #expect(line.hasPrefix("waiting-on-you: 1 question (d_abc)"))
        #expect(line.contains(CoworkTool.status.name))
    }

    @Test func `unread messages are counted across workers and every id is named`() {
        let nudge = WorkerNudge(rows: [row("d_a", unread: 2), row("d_b", unread: 1)])
        let line = try! #require(nudge.line)
        #expect(line.contains("unread: 3 messages (d_a, d_b)"))
        #expect(!line.contains("question"))
    }

    /// The two are DIFFERENT THINGS and the line keeps them apart. A question
    /// stops a worker dead; an unread message does not. A single count folding
    /// them together would tell an agent three things are pending and nothing
    /// about which one is holding a worker up.
    @Test func `a question and unread words are two clauses, never one count`() {
        let nudge = WorkerNudge(rows: [row("d_a", unread: 3, asking: true),
                                       row("d_b", unread: 1)])
        let line = try! #require(nudge.line)
        #expect(line.contains("1 question (d_a)"))
        #expect(line.contains("unread: 4 messages (d_a, d_b)"))
    }

    @Test func `one message and one question are said in the singular`() {
        let nudge = WorkerNudge(rows: [row("d_a", unread: 1, asking: true)])
        let line = try! #require(nudge.line)
        #expect(line.contains("1 question"))
        #expect(line.contains("1 message ("))
    }

    /// The structured view carries the same fact as data, because an agent
    /// branching on "is anybody waiting on me" must not have to parse English.
    @Test func `the structured view names the ids without anybody parsing prose`() {
        let nudge = WorkerNudge(rows: [row("d_a", unread: 2, asking: true), row("d_b", unread: 1)])
        let structured = Answer(nudge.entries).structured
        guard case let .object(members) = structured else {
            Issue.record("the nudge must be data as well as text: \(structured)")
            return
        }
        let named = Dictionary(members.map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
        #expect(named["waiting-on-you-question"] == .list([.string("d_a")]))
        #expect(named["waiting-on-you-unread"] == .list([.string("d_a"), .string("d_b")]))
        // A list with nothing in it is not stated: the clause it stands for is
        // already absent from the line.
        let onlyAsking = Answer(WorkerNudge(rows: [row("d_a", asking: true)]).entries).structured
        guard case let .object(only) = onlyAsking else { return }
        #expect(!only.contains { $0.key == "waiting-on-you-unread" })
    }

    /// EVERY TOOL'S SCHEMA ADMITS IT. The transport prepends the nudge to every
    /// reply and every schema in this module is closed, so a schema that did not
    /// declare these keys would make cowork's own answer fail validation at the
    /// client — silently, in the half nobody is reading at the time.
    @Test(arguments: CoworkTool.allCases)
    func `every tool declares the keys the nudge adds`(_ tool: CoworkTool) {
        let declared = Set(tool.outputSchema.properties.map(\.key))
        for property in WorkerNudge.schemaProperties {
            #expect(declared.contains(property.key),
                    "\(tool.name) would reject cowork's own nudge: \(property.key)")
        }
    }

    @Test func `a role tool declares them too`() {
        let declared = Set(CoworkTool.roleSchema.properties.map(\.key))
        for property in WorkerNudge.schemaProperties {
            #expect(declared.contains(property.key), "\(property.key)")
        }
    }
}
