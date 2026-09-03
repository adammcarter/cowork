/// WHAT ONE TOOL'S STRUCTURED ANSWER LOOKS LIKE, declared beside the code that
/// renders it.
///
/// A schema is a promise, and the only place a promise can be kept is next to
/// the thing that keeps it. Declared in the transport, this list would be a
/// second spelling of every key — the exact defect `ToolVocabulary` exists to
/// have already fixed on the way IN, where a tool's arguments were named twice
/// and two of the thirteen had drifted. So each renderer states its own output
/// schema in its own file, `main.swift` asks for it, and there is nowhere to put
/// a second copy.
///
/// **A field that is present only sometimes is declared optional, always.** A
/// schema saying a key is always there, when it is there for a settled dispatch
/// and not for a live one, is worse than no schema: it teaches a client to read
/// a key that will not be there, and the client finds out at the worst moment
/// rather than at the contract. Almost everything cowork answers with is
/// conditional — `verdict` while running, `cursor` at the end of a traversal,
/// every `origin-*` line on a record written before origins existed — so
/// `required` here is short on purpose.
///
/// **Closed where it can be closed.** `additionalProperties: false` is a real
/// claim: it says this list is the whole vocabulary. Every renderer in this
/// module states a fixed set of keys, so every schema here is closed, and the
/// suite's agreement property is what keeps that true — a key rendered and not
/// declared fails validation rather than reaching a client as a surprise.
public struct AnswerSchema: Equatable, Sendable {

    /// What one member holds.
    public indirect enum Kind: Equatable, Sendable {
        case string
        case number
        case boolean
        /// A repeated key: the same fact stated several times.
        case strings
        /// A list of sub-answers — rows of a page, models under a backend.
        case list(AnswerSchema)
        /// At most one sub-answer, under a key of its own.
        case object(AnswerSchema)
    }

    public struct Property: Equatable, Sendable {
        public let key: String
        public let kind: Kind
        public let required: Bool

        public init(_ key: String, _ kind: Kind, required: Bool = false) {
            self.key = key
            self.kind = kind
            self.required = required
        }
    }

    /// A family of keys numbered by cowork rather than named by it —
    /// `hands-attempt-1`, `hands-attempt-2`. Declared as a PATTERN rather than
    /// invented into an array, because the text spells them as separate keys and
    /// the two views may not disagree about what a key is called.
    public struct Patterned: Equatable, Sendable {
        public let pattern: String
        public let kind: Kind

        public init(_ pattern: String, _ kind: Kind) {
            self.pattern = pattern
            self.kind = kind
        }
    }

    public let properties: [Property]
    public let patterned: [Patterned]
    /// Whether this list is the whole vocabulary. True everywhere today; the
    /// parameter exists so a surface that genuinely cannot enumerate its keys
    /// has an honest way to say so rather than a false claim.
    public let closed: Bool

    public init(_ properties: [Property], patterned: [Patterned] = [],
                closed: Bool = true) {
        self.properties = properties
        self.patterned = patterned
        self.closed = closed
    }

    /// The JSON Schema document, as the same value tree the answers travel in —
    /// so `main.swift` converts one shape and not two.
    public var document: AnswerValue {
        var members: [AnswerValue.Member] = [
            .init(key: "type", value: .string("object")),
            .init(key: "properties",
                  value: .object(properties.map {
                      .init(key: $0.key, value: Self.node($0.kind))
                  })),
        ]
        if !patterned.isEmpty {
            members.append(.init(key: "patternProperties",
                                 value: .object(patterned.map {
                                     .init(key: $0.pattern, value: Self.node($0.kind))
                                 })))
        }
        let required = properties.filter(\.required).map { AnswerValue.string($0.key) }
        if !required.isEmpty {
            members.append(.init(key: "required", value: .list(required)))
        }
        members.append(.init(key: "additionalProperties", value: .boolean(!closed)))
        return .object(members)
    }

    private static func node(_ kind: Kind) -> AnswerValue {
        switch kind {
        case .string: .object([.init(key: "type", value: .string("string"))])
        case .number: .object([.init(key: "type", value: .string("integer"))])
        case .boolean: .object([.init(key: "type", value: .string("boolean"))])
        case .strings:
            .object([.init(key: "type", value: .string("array")),
                     .init(key: "items",
                           value: .object([.init(key: "type", value: .string("string"))]))])
        case let .list(schema):
            .object([.init(key: "type", value: .string("array")),
                     .init(key: "items", value: schema.document)])
        case let .object(schema):
            schema.document
        }
    }
}
