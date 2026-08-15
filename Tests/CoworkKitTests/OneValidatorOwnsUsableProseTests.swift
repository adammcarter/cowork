@testable import CoworkKit
import Foundation
import Testing

/// One validator owns "is this caller-supplied prose usable", and every
/// entrance asks it.
///
/// The rule — prose that instructs nothing is refused — was written at seven
/// sites with no helper. A whitespace-only value was found admitted at one of
/// them, and sweeping the pattern turned one defect into six: a correction made
/// once had six places it never reached.
///
/// ```
///   THE QUESTION   does this prose say anything, and does it fit
///   THE ORDER      BLANK first, then the ceiling
///   THE ENTRANCES  dispatch · followUp · standing prose · a role's
///                  description, template and standing · a slot's description
/// ```
///
/// **Every test here goes through the CALLER, never only the validator.** That
/// is the lesson `OneValidatorOwnsTheCredentialNameTests` records for the
/// credential name and it applies unchanged: "the validator is strict" and
/// "this entrance uses the validator" are two claims, and only the second one
/// protects anybody. A suite that tested the helper alone would stay green
/// while any entrance quietly kept its own copy of the rule.
///
/// Measured before this suite existed: of the seven entrances, a mutation
/// reverting the trim was caught at TWO and survived at FIVE — including both
/// task guards, which is where the original defect was fixed. The fix was real
/// and nothing was holding it in place.
@Suite
struct OneValidatorOwnsUsableProseTests {

    /// Spellings of "says nothing". Spaces, tabs and newlines all survive
    /// `isEmpty` and all instruct exactly as much as each other, so each one is
    /// a value the rule must refuse. `""` is deliberately NOT here: it is
    /// caught by `isEmpty` alone, so a test using it would pass whether or not
    /// the trim exists and would prove nothing about this rule.
    static let blankSpellings = [" ", "   ", "\t", "\n", " \t\n ", "\n\n"]

    // MARK: The dispatch entrances

    private static let helper = Descriptor(executable: "/bin/cat", arguments: [],
                                           taskDelivery: .stdinRaw)
    private static let configuration = Configuration(backends: ["helper": helper])

    private let control = RecordingProcessControl()
    private let events = RecordingProcessEventSource()
    private let registry: Registry
    private let dispatcher: Dispatcher

    init() {
        registry = Registry(records: DispatchRecordsSpy(), owner: Epoch.minted())
        dispatcher = Dispatcher(configuration: Self.configuration, registry: registry,
                                control: control, events: { [events] in events },
                                workspaces: WorkspacesStub())
    }

    /// A task of spaces reached a worker, which then had nothing to do and no
    /// way to say so, and cowork recorded an ordinary dispatch over it.
    @Test(arguments: blankSpellings)
    func `refuses a task that instructs nothing, before any worker starts`(blank: String) async {
        await #expect(throws: Dispatcher.Failure.refused(.emptyTask), """
        `dispatch` admitted a task of \(blank.debugDescription) — whitespace passes `isEmpty`, so \
        a worker would be started with nothing to do and the record would show an ordinary \
        dispatch over it.
        """) {
            try await dispatcher.dispatch(task: blank, backend: "helper", workspace: .unconfined)
        }
        // The refusal is worth nothing if it arrives after the spawn. ADR
        // order: every argument-shape refusal happens before any side effect.
        #expect(control.calls.isEmpty, "a refused dispatch still asked for a process")
    }

    /// The same rule at the other entrance. A resumed dispatch does not inherit
    /// its task — the caller supplies a new one — so it is a second doorway to
    /// the identical mistake, and it had no test either.
    @Test(arguments: blankSpellings)
    func `refuses a resumed task that instructs nothing`(blank: String) async {
        await #expect(throws: Dispatcher.Failure.refused(.emptyTask), """
        `followUp` admitted a task of \(blank.debugDescription). The task is the caller's new one \
        rather than the predecessor's, so this entrance needs the rule as much as `dispatch` does.
        """) {
            // The predecessor is never read: an unusable task is a fact about
            // the argument, decided ahead of every lookup and side effect. A
            // build that resolved the predecessor first would fail here with a
            // different refusal, which is the point of naming a missing one.
            try await dispatcher.followUp("no-such-predecessor", task: blank)
        }
        #expect(control.calls.isEmpty, "a refused follow-up still asked for a process")
    }

    /// The standing prose a dispatch carries. This one already had a journey;
    /// it is here so the whole rule is readable in one place, and so a caller
    /// test exists at the unit boundary too.
    @Test(arguments: blankSpellings)
    func `refuses standing prose that instructs nothing`(blank: String) {
        #expect(throws: StandingProse.Refusal.empty, """
        `StandingProse.admitting` returned prose for \(blank.debugDescription). The worker would \
        be handed a rules file of whitespace on every single turn.
        """) {
            _ = try StandingProse.admitting(blank)
        }
    }

    // MARK: The role entrances

    /// The same blank value, spelled so TOML carries it.
    ///
    /// A raw tab or newline inside a TOML basic string is not legal, so a role
    /// fixture has to escape them — and getting this wrong would make the
    /// parser refuse the FIXTURE rather than the blank value, producing a green
    /// test that never exercised the rule at all.
    private static func tomlEscaped(_ blank: String) -> String {
        blank
            .replacingOccurrences(of: "\t", with: "\\t")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    private static let wellFormed = """
    name = "review"
    description = "Review a target against a brief."

    [[slot]]
    name = "brief"
    description = "The shared brief."
    ---
    Brief:
    {brief}
    """

    private static let withStanding = """
    name = "review"
    description = "Review a target against a brief."
    standing = "Re-read the plan before every step.\\n"

    [[slot]]
    name = "brief"
    description = "The shared brief."
    ---
    Brief:
    {brief}
    """

    /// A role's description travels into every `tools/list` an orchestrator
    /// reads, so a blank one publishes a tool that says nothing about itself.
    @Test(arguments: blankSpellings)
    func `refuses a role description that says nothing`(blank: String) throws {
        let text = Self.wellFormed.replacingOccurrences(
            of: "description = \"Review a target against a brief.\"",
            with: "description = \"\(Self.tomlEscaped(blank))\"")
        #expect(throws: Role.Refused.missingDescription, """
        A role whose description is \(blank.debugDescription) parsed. Present-and-blank is not \
        present: the orchestrator would list a tool whose description instructs nothing.
        """) {
            try Role.parse(text, origin: .global)
        }
    }

    /// The template is what the worker is actually asked to do. A blank one is
    /// a role that dispatches an empty brief.
    @Test(arguments: blankSpellings)
    func `refuses a role template that says nothing`(blank: String) throws {
        #expect(throws: Role.Refused.emptyTemplate, """
        A role whose template is \(blank.debugDescription) parsed, so composing it would hand a \
        worker a task with nothing in it.
        """) {
            try Role.parse("name = \"x\"\ndescription = \"y\"\n---\n\(blank)", origin: .global)
        }
    }

    /// Present and blank is not absent. A role with no `standing` key has no
    /// every-turn rules; a role with a blank one has a rule set that says
    /// nothing, which `dispatch` already refuses by name as `standing.empty`.
    /// One rule, two entrances — and only one of them was tested.
    @Test(arguments: blankSpellings)
    func `refuses a role standing that says nothing`(blank: String) throws {
        let text = Self.withStanding.replacingOccurrences(
            of: "standing = \"Re-read the plan before every step.\\n\"",
            with: "standing = \"\(Self.tomlEscaped(blank))\"")
        #expect(throws: Role.Refused.emptyStanding, """
        A role whose standing is \(blank.debugDescription) parsed. The worker would be handed a \
        rules file of whitespace on every turn — the shape `dispatch` refuses as `standing.empty`.
        """) {
            try Role.parse(text, origin: .global)
        }
    }

    /// A slot's description is the instruction the caller reads when filling
    /// the slot. Blank, and the caller is asked for a value with no idea what
    /// it is for.
    @Test(arguments: blankSpellings)
    func `refuses a slot description that says nothing`(blank: String) throws {
        let text = Self.wellFormed.replacingOccurrences(
            of: "description = \"The shared brief.\"",
            with: "description = \"\(Self.tomlEscaped(blank))\"")
        #expect(throws: Role.Refused.slotWithoutDescription("brief"), """
        A slot whose description is \(blank.debugDescription) parsed, so the caller is asked to \
        fill `brief` with no statement of what it is for.
        """) {
            try Role.parse(text, origin: .global)
        }
    }
}
