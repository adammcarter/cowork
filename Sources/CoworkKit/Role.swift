import CryptoKit
import Foundation

/// One declared injection point of a role's template (ADR 013 clause 4).
///
/// Name, description, required-or-optional, and text — the four things a slot
/// is, and the whole of it. There is no type beyond text, no default value, and
/// no catch-all: a role that accepted arbitrary keys would be `dispatch` with
/// extra steps, and a slot that accepts anything guarantees nothing.
public struct RoleSlot: Equatable, Sendable {
    public let name: String
    /// What the caller is being asked for. It reaches the orchestrating model
    /// through the tool schema, so it is prose a person wrote and never
    /// cowork's paraphrase of one.
    public let description: String
    /// Whether an invocation without it is refused. A slot is required unless
    /// its file says `required = false`, because the common case for declaring
    /// a slot at all is that the template cannot be filled without it.
    public let required: Bool

    public init(name: String, description: String, required: Bool) {
        self.name = name
        self.description = description
        self.required = required
    }
}

/// Which template produced a dispatch, frozen into its record (ADR 013
/// clause 6).
///
/// The DIGEST is the point. A name alone would answer "which template was
/// this?" with whatever the file says today, so a role edited after the fact
/// would rewrite the history of every dispatch it ever started. The digest is
/// what makes the claim survive the file changing, or the file going.
///
/// `nil` on a record means the dispatch was not started through a role — which
/// is every dispatch on every disk from before roles existed, and every
/// ordinary `dispatch` call after them. It is never a licence to guess.
public struct RoleProvenance: Equatable, Sendable {
    public let name: String
    public let digest: String
    public let origin: Role.Origin

    public init(name: String, digest: String, origin: Role.Origin) {
        self.name = name
        self.digest = digest
        self.origin = origin
    }

    /// The tool that carried it, rebuilt from what the record stores rather
    /// than from a role file that may no longer be there.
    public var tool: String { origin.prefix + name }
}

public extension Role {
    /// What a dispatch started from this role records about it.
    var provenance: RoleProvenance {
        RoleProvenance(name: name, digest: digest, origin: origin)
    }
}

/// A role: a validated task template that appears as its own MCP tool and
/// mechanically starts one ordinary dispatch (ADR 013).
///
/// ```
///   name = "review"                    the tool becomes role_review
///   description = "..."                what the orchestrator reads
///
///   [[slot]]                           declared and CLOSED: no catch-all,
///   name = "brief"                     no "extra instructions", no
///   description = "..."                undeclared key accepted
///   required = false                   optional; the default is required
///   ---
///   ... {brief} ...                    the template. {{ and }} are literal
/// ```
///
/// **A role is DATA.** Clause 1 lists what it may never contain — an
/// executable, a backend, a credential, an environment, a profile, a workspace
/// path, a timeout, a standing instruction, a teardown hook, or a nested
/// dispatch plan — and the front matter's closed schema is how that list is
/// enforced rather than merely stated: any key but `name`, `description` and
/// `slot` is refused by name.
///
/// **Validation fails closed** (clause 10). A role cowork cannot fully validate
/// is not exposed at all. The tool list is the orchestrator's prompt surface,
/// and a half-valid role there is a tool that misleads a caller about what it
/// will do before any task exists.
public struct Role: Equatable, Sendable {

    /// Where a role came from. It decides the tool's namespace and appears in
    /// the tool description and in every result (clauses 2 and 8), because a
    /// caller reading a tool list has to be able to tell a template their user
    /// installed from one that arrived with a cloned repository.
    public enum Origin: String, Equatable, Sendable, CaseIterable {
        case global
        case project

        /// The prefix a role of this origin is served under. Neither can ever
        /// collide with a core tool name: no core tool begins with `role_`.
        public var prefix: String {
            switch self {
            case .global: "role_"
            case .project: "project_role_"
            }
        }
    }

    public let name: String
    public let description: String
    /// In the order the file declares them, which is the order a reader of the
    /// file expects to be asked for them.
    public let slots: [RoleSlot]
    /// The body verbatim, placeholders still in place.
    public let template: String
    /// The role's OWN standing prose, placeholders still in place, or `nil`
    /// where the file declares none (ADR 013 clause 1 as amended, and the
    /// permission [ADR 025](025) clause 9 had already granted).
    ///
    /// **Why this one key came off the prohibition list and the others did
    /// not.** `standing` is the only thing on it that a role NEEDS in order to
    /// be itself. A template body is delivered once, on the first turn; standing
    /// is what the worker has in front of it on every turn. So a role whose
    /// purpose IS a set of operating rules — re-read the plan file before each
    /// step, never work from memory of it, tick and commit in the same action —
    /// could state those rules in its template and then watch them fade out of
    /// the worker's context, which is precisely the failure the role exists to
    /// prevent. Every other forbidden item chooses a WORKER or an AUTHORITY, and
    /// none of them is like this.
    ///
    /// The risk the prohibition was guarding — an author smuggling in
    /// instructions the dispatcher cannot see — is answered by disclosure rather
    /// than by absence: the rendered prose comes back in the invocation reply,
    /// and the role's name, origin and digest ride on the record as they always
    /// did.
    public let standing: String?
    /// `sha256:<hex>` over the file's exact bytes.
    ///
    /// Over the FILE and not over the parsed object, so that a change to any
    /// part of it — a description, a slot's optionality, a word of the template
    /// — is a different digest. It travels into the dispatch record so a
    /// settled dispatch can say which template produced it without relying on
    /// the file still being there, or still saying what it said (clause 6).
    public let digest: String
    public let origin: Origin

    /// The one MCP tool this role becomes.
    public var tool: String { origin.prefix + name }

    public init(name: String, description: String, slots: [RoleSlot],
                template: String, digest: String, origin: Origin,
                standing: String? = nil) {
        self.name = name
        self.description = description
        self.slots = slots
        self.template = template
        self.digest = digest
        self.origin = origin
        self.standing = standing
    }

    // MARK: The bounds

    /// The template's ceiling, and `StandingProse`'s number rather than a
    /// second one to remember. Refused rather than trimmed, for the reason a
    /// standing instruction is: a template cut in half is a task whose author
    /// believes it says something it no longer says.
    public static var templateCeilingBytes: Int { StandingProse.ceilingBytes }

    /// The description's ceiling, and much smaller, because a description is
    /// not carried to a worker — it is interpolated into every `tools/list` the
    /// orchestrating model reads, before any task exists. A role that could
    /// write 64 KiB there would be a role that owns the caller's prompt.
    public static let descriptionCeilingBytes = 2048

    /// The longest a role's name may be. The tool name a client sees is this
    /// plus a prefix, and a tool nobody can read in a list is one nobody picks.
    public static let nameCeiling = 48

    /// The names a role tool's schema already uses for the CALLER's choices
    /// (ADR 013 clause 3, ADR 016 clause 12). A slot may not take one of them.
    ///
    /// Without this rule a role declaring a slot called `backend` would put the
    /// choice of worker inside the template's own schema, where the role's
    /// author decides what it means — and clause 3's whole point is that the
    /// orchestrator still chooses the backend and the workspace.
    public static let dispatchChoices: Set<String> = ["backend", "workspace", "interactive",
                                                      "standing", "teardown"]

    // MARK: Why a role is refused

    /// Every one of these prevents the role from being EXPOSED (clause 10).
    ///
    /// Each names cowork's own word for the fault and, where it helps, the key
    /// or the placeholder — all of which cowork either chose or validated. None
    /// carries a line, a value, or the parser's account of one: a role
    /// directory may be a project's, which is untrusted input arriving with a
    /// cloned repository, and a line that would not parse is a run of bytes
    /// nobody has established the meaning of.
    public enum Refused: Error, Equatable, Sendable, CustomStringConvertible {
        case missingSeparator
        case malformedFrontMatter
        case unknownKey(String)
        case missingName
        case unusableName
        case nameClaimsThePrefix
        case missingDescription
        case oversizedDescription(bytes: Int)
        case slotIsNotATable
        case slotWithoutName
        case unusableSlotName
        case slotWithoutDescription(String)
        case slotNameIsADispatchChoice(String)
        case duplicateSlot(String)
        case unknownSlotKey(String)
        case undeclaredPlaceholder(String)
        case emptyTemplate
        case oversizedTemplate(bytes: Int)
        case emptyStanding
        case oversizedStanding(bytes: Int)

        public var description: String {
            switch self {
            case .missingSeparator:
                """
                role.no-separator: a role file is front matter, then a line that is exactly \
                `---`, then the template. Without the separator there is no template, and a \
                role with no template composes nothing
                """
            case .malformedFrontMatter:
                """
                role.front-matter-not-toml: the front matter is not readable TOML. Where the \
                fault is goes unsaid: the parser's account of it quotes the line it choked on, \
                and a role directory may be a project's
                """
            case let .unknownKey(key):
                """
                role.unknown-key: `\(key)` is not something a role may carry. A role is DATA — \
                a name, a description, its slots and its template — and never an executable, a \
                backend, a credential, an environment, a profile, a workspace, a timeout, a \
                standing instruction, a teardown hook or a nested dispatch
                """
            case .missingName:
                "role.no-name: a role names the tool it becomes, and this file names none"
            case .unusableName:
                """
                role.unusable-name: a role's name becomes a tool name, so it is lower-case \
                ASCII letters, digits and underscores, beginning with a letter, at most \
                \(Role.nameCeiling) characters
                """
            case .nameClaimsThePrefix:
                """
                role.name-claims-the-prefix: `role_` and `project_role_` are cowork's, and \
                they say which origin a role came from. A role that spelled one itself would \
                be claiming an origin it does not have
                """
            case .missingDescription:
                """
                role.no-description: a role with no description is a tool an orchestrator can \
                see and cannot choose
                """
            case let .oversizedDescription(bytes):
                """
                role.description-too-large: \(bytes) bytes, over \
                \(Role.descriptionCeilingBytes). A description is interpolated into every \
                tool list the orchestrating model reads, before any task exists
                """
            case .slotIsNotATable:
                "role.slot-not-a-table: `slot` is a list of declared slots, written `[[slot]]`"
            case .slotWithoutName:
                "role.slot-no-name: a slot is named, because that is what a caller fills"
            case .unusableSlotName:
                """
                role.unusable-slot-name: a slot's name is lower-case ASCII letters, digits and \
                underscores, beginning with a letter — it is a schema property and a template \
                placeholder, and both have to spell it the same way
                """
            case let .slotWithoutDescription(name):
                """
                role.slot-no-description: `\(name)` asks the caller for something without \
                saying what. The description is what reaches the orchestrating model
                """
            case let .slotNameIsADispatchChoice(name):
                """
                role.slot-is-a-dispatch-choice: `\(name)` is one of the dispatch choices the \
                CALLER makes — \(Role.dispatchChoices.sorted().joined(separator: ", ")). A slot \
                by that name would put the choice in the template's schema, where a role's \
                author decides what it means, and a role never chooses a worker
                """
            case let .duplicateSlot(name):
                """
                role.duplicate-slot: `\(name)` is declared twice, so which declaration governs \
                would be decided by where it happens to sit in the file
                """
            case let .unknownSlotKey(key):
                """
                role.unknown-slot-key: a slot is a name, a description and whether it is \
                required; `\(key)` is none of those
                """
            case let .undeclaredPlaceholder(name):
                """
                role.undeclared-placeholder: the template reads `{\(name)}` and declares no \
                such slot, so it could never be filled. Write `{{\(name)}}` for a literal one
                """
            case .emptyTemplate:
                "role.empty-template: the template says nothing, so this role composes nothing"
            case let .oversizedTemplate(bytes):
                """
                role.template-too-large: \(bytes) bytes, over \(Role.templateCeilingBytes). \
                Refused rather than trimmed: a template cut in half is a task whose author \
                believes it still says what it said
                """
            case .emptyStanding:
                """
                role.empty-standing: `standing` is present and says nothing. A role may leave \
                it out — that is a role with no every-turn rules — but an empty rule set \
                delivered to a worker is a file with nothing in it, and cowork refuses the same \
                shape by name on `dispatch_start`
                """
            case let .oversizedStanding(bytes):
                """
                role.standing-too-large: \(bytes) bytes, over \(Role.templateCeilingBytes). \
                Refused rather than trimmed, for the reason `dispatch_start` refuses it: a rule \
                cut \
                in half is worse than an absent one, because its author believes it still binds
                """
            }
        }
    }

    /// Why an invocation cannot be rendered. Separate from `Refused` because
    /// these are faults of the CALL and never of the file — the role is valid,
    /// and what arrived does not fill it.
    public enum Unfilled: Error, Equatable, Sendable, CustomStringConvertible {
        case missingSlot(String)
        case unknownSlot(String)

        public var description: String {
            switch self {
            case let .missingSlot(name):
                "`\(name)` is a required slot of this role, and no value was given for it"
            case let .unknownSlot(name):
                """
                `\(name)` is not a slot this role declares. A role's slots are closed: an \
                undeclared key is refused rather than appended as extra instructions
                """
            }
        }
    }

    // MARK: Reading one

    /// The line that separates front matter from template. The FIRST line that
    /// is exactly this, so a `---` inside the template is left alone.
    private static let separator = "---"

    public static func parse(_ text: String, origin: Origin) throws(Refused) -> Role {
        let lines = text.components(separatedBy: "\n")
        guard let separatorIndex = lines.firstIndex(of: separator) else {
            throw .missingSeparator
        }
        let frontMatter = lines[..<separatorIndex].joined(separator: "\n")
        let template = lines[(separatorIndex + 1)...].joined(separator: "\n")

        let document: [String: CoworkTOML.Value]
        do {
            document = try CoworkTOML.read(frontMatter)
        } catch {
            throw .malformedFrontMatter
        }

        // THE CLOSED SCHEMA, and it is clause 1's enforcement rather than its
        // restatement. Checked before anything is read, so a file naming a
        // backend is refused for naming one rather than served with the key
        // passed over.
        for key in document.keys.sorted()
        where !["name", "description", "slot", "standing"].contains(key) {
            throw .unknownKey(key)
        }

        guard let name = document["name"]?.string, !name.isEmpty else { throw .missingName }
        guard usableIdentifier(name), name.count <= nameCeiling else { throw .unusableName }
        for prefix in Origin.allCases.map(\.prefix) where name.hasPrefix(prefix) {
            throw .nameClaimsThePrefix
        }

        // ABSENT and BLANK are the same answer here — both are `missingDescription`
        // — but they are still two different findings, so the key's absence is
        // decided first and the prose question is asked of a value that exists.
        guard let description = document["description"]?.string else {
            throw .missingDescription
        }
        switch UsableProse.judging(description, ceiling: descriptionCeilingBytes) {
        case .blank: throw .missingDescription
        case let .oversized(bytes): throw .oversizedDescription(bytes: bytes)
        case .usable: break
        }

        let slots = try declaredSlots(document["slot"])

        switch UsableProse.judging(template, ceiling: templateCeilingBytes) {
        case .blank: throw .emptyTemplate
        case let .oversized(bytes): throw .oversizedTemplate(bytes: bytes)
        case .usable: break
        }

        // PRESENT AND EMPTY IS NOT ABSENT. A role with no `standing` key has no
        // every-turn rules; a role with an empty one has a rule set that says
        // nothing, and handing a worker a file with nothing in it is the shape
        // `dispatch` already refuses as `standing.empty`.
        let standing: String?
        switch document["standing"] {
        case .none:
            standing = nil
        case let value?:
            guard let prose = value.string else { throw .unknownKey("standing") }
            // PRESENT AND BLANK IS NOT PRESENT — the same rule `dispatch`
            // refuses by name as `standing.empty`, and now literally the same
            // code answering it. One rule, two entrances, one place to correct.
            switch UsableProse.judging(prose, ceiling: templateCeilingBytes) {
            case .blank: throw .emptyStanding
            case let .oversized(bytes): throw .oversizedStanding(bytes: bytes)
            case .usable: standing = prose
            }
        }

        // A placeholder with no slot behind it is a hole that could never be
        // filled. Refused NOW rather than rendered as literal text at dispatch
        // time, when the caller has already been told the role would compose
        // their task.
        //
        // Over the STANDING as well as the template, because the standing is
        // substituted by the same pass: a build that validated only the template
        // would deliver the literal characters `{brief}` to a worker as one of
        // its every-turn rules, which is a hole in the rules rather than a rule.
        let declared = Set(slots.map(\.name))
        for placeholder in placeholders(in: template) + placeholders(in: standing ?? "")
        where !declared.contains(placeholder) {
            throw .undeclaredPlaceholder(placeholder)
        }

        return Role(name: name, description: description, slots: slots, template: template,
                    digest: digest(of: text), origin: origin, standing: standing)
    }

    private static func declaredSlots(
        _ value: CoworkTOML.Value?
    ) throws(Refused) -> [RoleSlot] {
        guard let value else { return [] }
        guard let entries = value.array else { throw .slotIsNotATable }

        var slots: [RoleSlot] = []
        var seen: Set<String> = []
        for entry in entries {
            guard let table = entry.table else { throw .slotIsNotATable }
            for key in table.keys.sorted()
            where !["name", "description", "required"].contains(key) {
                throw .unknownSlotKey(key)
            }
            guard let name = table["name"]?.string, !name.isEmpty else { throw .slotWithoutName }
            guard usableIdentifier(name), name.count <= nameCeiling else {
                throw .unusableSlotName
            }
            guard !dispatchChoices.contains(name) else {
                throw .slotNameIsADispatchChoice(name)
            }
            guard seen.insert(name).inserted else { throw .duplicateSlot(name) }
            guard let description = table["description"]?.string else {
                throw .slotWithoutDescription(name)
            }
            switch UsableProse.judging(description, ceiling: descriptionCeilingBytes) {
            case .blank: throw .slotWithoutDescription(name)
            case let .oversized(bytes): throw .oversizedDescription(bytes: bytes)
            case .usable: break
            }
            // Absent means REQUIRED. A slot declared at all is normally one the
            // template cannot do without, and a default of optional would let a
            // caller omit the whole brief and be handed a task with a hole in it.
            slots.append(RoleSlot(name: name, description: description,
                                  required: table["required"]?.boolean ?? true))
        }
        return slots
    }

    // MARK: Filling one

    /// The rendered task, from this role and these values, and nothing else
    /// (clause 5).
    ///
    /// ```
    ///   {{     one literal {          the only escape there is
    ///   }}     one literal }
    ///   {slot} the value, VERBATIM    never rescanned, so a value that
    ///                                 looks like a placeholder stays text
    ///   {…}    left exactly as it is  parse already refused an undeclared
    ///                                 identifier-shaped one
    /// ```
    ///
    /// Cowork substitutes and escapes. It does not paraphrase, improve,
    /// summarise, or add prose of its own — the task the worker gets is the one
    /// the role's author wrote with the caller's values in it.
    public func render(_ values: [String: String]) throws(Unfilled) -> String {
        try check(values)
        return substituted(template, values)
    }

    /// The role's OWN standing, with the caller's values in it — or `nil` where
    /// the file declares none.
    ///
    /// The same pass as `render`, deliberately: a role's rules and a role's task
    /// are the same author's prose reaching the same worker, and two
    /// substitution rules would be two ways for `{brief}` to mean different
    /// things in one file.
    public func renderStanding(_ values: [String: String]) throws(Unfilled) -> String? {
        guard let standing else { return nil }
        try check(values)
        return substituted(standing, values)
    }

    private func check(_ values: [String: String]) throws(Unfilled) {
        let declared = Set(slots.map(\.name))
        for name in values.keys.sorted() where !declared.contains(name) {
            throw .unknownSlot(name)
        }
        for slot in slots where slot.required && values[slot.name] == nil {
            throw .missingSlot(slot.name)
        }
    }

    private func substituted(_ template: String, _ values: [String: String]) -> String {
        let declared = Set(slots.map(\.name))
        // ONE left-to-right pass. A second pass over inserted text is what
        // would let a caller's value become a placeholder, which is the
        // recursive substitution clause 10 refuses.
        var rendered = ""
        var rest = Substring(template)
        while let open = rest.firstIndex(where: { $0 == "{" || $0 == "}" }) {
            rendered += rest[..<open]
            let brace = rest[open]
            let afterBrace = rest.index(after: open)
            // A doubled brace is one literal brace, whichever brace it is.
            if afterBrace < rest.endIndex, rest[afterBrace] == brace {
                rendered.append(brace)
                rest = rest[rest.index(after: afterBrace)...]
                continue
            }
            if brace == "{", let close = rest[afterBrace...].firstIndex(of: "}") {
                let token = String(rest[afterBrace..<close])
                if declared.contains(token) {
                    // An optional slot nobody filled renders as nothing. That
                    // is what optional MEANS here: the template's author wrote
                    // the surrounding prose knowing the value might be absent.
                    rendered += values[token] ?? ""
                    rest = rest[rest.index(after: close)...]
                    continue
                }
            }
            rendered.append(brace)
            rest = rest[afterBrace...]
        }
        rendered += rest
        return rendered
    }

    // MARK: Reading the template's placeholders

    /// The `{slot}` identifiers a template references. Word-shaped only, so
    /// `{}` and `{ spaces }` are literal text; and doubled braces are skipped,
    /// so `{{brief}}` asks for no slot at all.
    private static func placeholders(in template: String) -> [String] {
        var found: [String] = []
        var rest = Substring(template)
        while let open = rest.firstIndex(where: { $0 == "{" || $0 == "}" }) {
            let brace = rest[open]
            let afterBrace = rest.index(after: open)
            if afterBrace < rest.endIndex, rest[afterBrace] == brace {
                rest = rest[rest.index(after: afterBrace)...]
                continue
            }
            if brace == "{", let close = rest[afterBrace...].firstIndex(of: "}") {
                let token = String(rest[afterBrace..<close])
                if usableIdentifier(token) {
                    found.append(token)
                    rest = rest[rest.index(after: close)...]
                    continue
                }
            }
            rest = rest[afterBrace...]
        }
        return found
    }

    /// Lower-case ASCII letters, digits and underscores, beginning with a
    /// letter. Deliberately narrower than a tool name has to be: a name that
    /// differs from another only by case is one a caller reads as the same
    /// name, and a role set where two tools look identical in a list is a role
    /// set nobody can choose from.
    private static func usableIdentifier(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first, first.isASCIILowercaseLetter else {
            return false
        }
        return text.unicodeScalars.allSatisfy {
            $0.isASCIILowercaseLetter || ("0"..."9").contains($0) || $0 == "_"
        }
    }

    private static func digest(of text: String) -> String {
        "sha256:" + SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }
            .joined()
    }
}

private extension Unicode.Scalar {
    var isASCIILowercaseLetter: Bool { ("a"..."z").contains(self) }
}
