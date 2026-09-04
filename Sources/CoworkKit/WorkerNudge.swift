import Foundation

/// WHAT THIS SESSION'S WORKERS ARE WAITING TO TELL IT, on the front of every
/// reply.
///
/// The monitor is the channel an agent WATCHES; this is the one it cannot help
/// reading. An agent that never started a monitor — which is most of them, most
/// of the time — learns that a child spoke only by calling `dispatch_status` on
/// the right dispatch at the right moment, and nothing prompts it to. So a
/// worker that asked a question sits blocked until its parent happens to look,
/// and "happens to look" is not a mechanism.
///
/// ```
///   waiting-on-you   a worker STOPPED on a question. it will not move again
///                    until this caller answers, so it is named first and
///                    counted separately from anything merely unread.
///   unread           messages this caller has not been shown. "shown" means a
///                    status of that dispatch was rendered for this caller —
///                    `dispatch_status`, `dispatch_wait`, `dispatch_cancel`,
///                    `dispatch_finish` all go through the one renderer, and
///                    that renderer carries the worker's words in full.
/// ```
///
/// **It is a nudge and never a delivery.** The words themselves are not here:
/// they are bounded, escaped and rendered by `Status`, and a second rendering of
/// somebody else's text on the front of every reply would be a second escaping
/// surface to keep in step. What is here is a count and an identifier — enough
/// for an agent to know it must look, and nothing it could act on without
/// looking.
public struct WorkerNudge: Equatable, Sendable {
    /// One dispatch with something outstanding.
    public struct Row: Equatable, Sendable {
        public let id: DispatchID
        /// Messages this caller has not been shown.
        public let unread: Int
        /// Whether the worker is stopped on a question nobody has answered.
        public let asking: Bool

        public init(id: DispatchID, unread: Int, asking: Bool) {
            self.id = id
            self.unread = unread
            self.asking = asking
        }
    }

    public let rows: [Row]

    public init(rows: [Row]) { self.rows = rows }

    /// Nothing outstanding is nothing said. A nudge on every reply whether or
    /// not there is anything to nudge about is a line an agent learns to skip,
    /// and then the one that matters is skipped with it.
    public var isSilent: Bool { rows.isEmpty }

    /// The dispatches with a question, and the dispatches with unread words.
    public var asking: [DispatchID] { rows.filter(\.asking).map(\.id) }
    public var unread: [Row] { rows.filter { $0.unread > 0 } }

    /// The one line, in cowork's own words.
    ///
    /// Every identifier is cowork's own mint, so nothing here is anybody else's
    /// text — which is why this line may be `.exact` and why it cannot be forged
    /// by a worker. A worker's words never appear in it.
    public var line: String? {
        guard !isSilent else { return nil }
        var clauses: [String] = []
        let asking = asking
        if !asking.isEmpty {
            clauses.append("\(asking.count) \(asking.count == 1 ? "question" : "questions") "
                + "(\(asking.map(\.value).joined(separator: ", ")))")
        }
        let unread = unread
        if !unread.isEmpty {
            let total = unread.reduce(0) { $0 + $1.unread }
            clauses.append("unread: \(total) \(total == 1 ? "message" : "messages") "
                + "(\(unread.map(\.id.value).joined(separator: ", ")))")
        }
        return "waiting-on-you: " + clauses.joined(separator: "; ")
            + " — call \(CoworkTool.status.name) on each to read what they said"
    }

    /// The nudge as answer ENTRIES, so a reply that carries it states it once and
    /// has both views of it. The text view is the line above; the structured view
    /// is a count and two lists, because an agent branching on "is anybody
    /// waiting" must not have to parse English to do it.
    public var entries: [Answer.Entry] {
        guard let line else { return [] }
        var entries: [Answer.Entry] = [
            .field("waiting-on-you", .exact(String(line.dropFirst("waiting-on-you: ".count)))),
        ]
        // A LIST WITH NOTHING IN IT IS NOT STATED. An empty repeated entry
        // renders a bare key in the text and an empty array in the structure,
        // and neither is a fact: the clause it would stand for is already absent
        // from the line above.
        if !asking.isEmpty {
            entries.append(.repeated("waiting-on-you-question", asking.map { .exact($0.value) }))
        }
        if !unread.isEmpty {
            entries.append(.repeated("waiting-on-you-unread",
                                     unread.map { .exact($0.id.value) }))
        }
        return entries
    }

    /// The keys `entries` can state, for every tool's output schema to declare.
    ///
    /// Optional, always: the ordinary reply carries none of them, and a schema
    /// that made them required would describe a reply cowork almost never sends.
    public static var schemaProperties: [AnswerSchema.Property] {
        [.init("waiting-on-you", .string),
         .init("waiting-on-you-question", .strings),
         .init("waiting-on-you-unread", .strings)]
    }
}

public extension AnswerSchema {
    /// The same schema, also admitting the nudge every reply may carry.
    ///
    /// ONE PLACE, applied where a tool's output schema is declared, because the
    /// nudge is prepended by one function at the transport and a schema that
    /// forgot it would refuse cowork's own answer. Every schema in this module
    /// is closed, so this is not a courtesy: an undeclared key is a validation
    /// failure at the client.
    var alsoCarryingTheNudge: AnswerSchema {
        AnswerSchema(WorkerNudge.schemaProperties + properties,
                     patterned: patterned, closed: closed)
    }
}
