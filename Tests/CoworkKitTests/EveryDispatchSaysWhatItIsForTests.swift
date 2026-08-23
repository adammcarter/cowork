@testable import CoworkKit
import Foundation
import Testing

/// **Every dispatch says what it is for, in the words of whoever handed the
/// work over.**
///
/// A panel following a fleet could say `codex-terra-xhigh · 75BF21A2` and the
/// opening 120 characters of a brief — which for a real brief is its standing
/// rules, identical on every row. True, and unrecognisable: the person who
/// started the work could not tell their own lanes apart.
///
/// ```
///   THE LABEL     the caller's, five words, frozen at birth
///   NEVER         derived by cowork from the task — a label that moves under
///                 the reader is worse than none for the one job it has
///   THE CEILING   120 bytes, refused rather than trimmed
/// ```
///
/// The demand that a label BE there is made at the tool, where a caller is.
/// What this suite pins is everything below it: that the label survives to the
/// record, that an unusable one is refused before any side effect, and that a
/// record from before intents existed still reads.
@Suite
struct EveryDispatchSaysWhatItIsForTests {

    private static let helper = Descriptor(executable: "/bin/cat", arguments: [],
                                           taskDelivery: .stdinRaw)
    private static let configuration = Configuration(backends: ["helper": helper])

    /// Spellings of "says nothing" — the same set the task guard is held to.
    /// `""` is deliberately absent: `isEmpty` alone catches it, so it would
    /// pass whether or not the trim exists.
    static let blankSpellings = [" ", "   ", "\t", "\n", " \t\n ", "\n\n"]

    private let control = RecordingProcessControl()
    private let events = RecordingProcessEventSource()
    private let records = DispatchRecordsSpy()
    private let registry: Registry
    private let dispatcher: Dispatcher

    init() {
        registry = Registry(records: records, owner: Epoch.minted())
        dispatcher = Dispatcher(configuration: Self.configuration, registry: registry,
                                control: control, events: { [events] in events },
                                workspaces: WorkspacesStub())
    }

    // MARK: What the caller said, kept

    @Test func `the label the caller wrote is what the record carries`() async throws {
        let id = try await dispatcher.dispatch(task: "audit the placement engine",
                                               backend: "helper", workspace: .unconfined,
                                               intent: "chasing the token bug")
        let record = try #require(try await registry.record(id))

        #expect(record.intent == "chasing the token bug", """
        The record carried \(record.intent.debugDescription) — cowork either dropped the caller's \
        label or wrote one of its own. Both leave the panel naming work nobody recognises.
        """)
    }

    /// The label is not the task and the task is not the label. A build that
    /// crossed them would put a brief on a panel and five words in front of a
    /// worker, and both mistakes look plausible from one side only.
    @Test func `the label never becomes the task`() async throws {
        let id = try await dispatcher.dispatch(task: "audit the placement engine",
                                               backend: "helper", workspace: .unconfined,
                                               intent: "chasing the token bug")
        let record = try #require(try await registry.record(id))

        #expect(record.task == "audit the placement engine")
        #expect(record.intent != record.task)
    }

    // MARK: Refusals, before anything happens

    @Test(arguments: blankSpellings)
    func `refuses a label that names nothing, before any worker starts`(blank: String) async {
        await #expect(throws: Dispatcher.Failure.refused(.emptyIntent), """
        `dispatch` admitted an intent of \(blank.debugDescription). Whitespace passes `isEmpty`, \
        so the row would carry a label that renders as nothing and the work would be as \
        unrecognisable as if nobody had labelled it.
        """) {
            try await dispatcher.dispatch(task: "real work", backend: "helper",
                                          workspace: .unconfined, intent: blank)
        }
        #expect(control.calls.isEmpty, "a refused dispatch still asked for a process")
    }

    /// The same rule at the other entrance. A resumed dispatch is a new one and
    /// supplies its own label, so it is a second doorway to the same mistake.
    @Test(arguments: blankSpellings)
    func `refuses a resumed label that names nothing`(blank: String) async {
        await #expect(throws: Dispatcher.Failure.refused(.emptyIntent), """
        `followUp` admitted an intent of \(blank.debugDescription). A resume is a NEW dispatch \
        with its own label, so this entrance needs the rule as much as `dispatch` does.
        """) {
            // The predecessor is never read: an unusable label is a fact about
            // the argument, decided ahead of every lookup and side effect.
            try await dispatcher.followUp("no-such-predecessor", task: "real work", intent: blank)
        }
        #expect(control.calls.isEmpty, "a refused follow-up still asked for a process")
    }

    /// Refused rather than trimmed. A label cut mid-thought reads
    /// `closing Pokemon milestones 1 and…`, which tells the reader there was
    /// more and not what it was — worse than the shorter one they would have
    /// written had they been told.
    @Test func `refuses a label longer than a person reads at a glance`() async {
        let brief = String(repeating: "a", count: Dispatcher.intentCeiling + 1)

        await #expect(throws: Dispatcher.Failure
            .refused(.oversizedIntent(bytes: brief.utf8.count,
                                      ceiling: Dispatcher.intentCeiling)), """
        A \(brief.utf8.count)-byte intent was admitted against a ceiling of \
        \(Dispatcher.intentCeiling). This is the argument a caller transposes the brief into, and \
        admitting one puts the whole brief on a panel row that has space for five words.
        """) {
            try await dispatcher.dispatch(task: "real work", backend: "helper",
                                          workspace: .unconfined, intent: brief)
        }
        #expect(control.calls.isEmpty, "a refused dispatch still asked for a process")
    }

    /// The ceiling is measured in BYTES, so a label of multi-byte characters is
    /// judged by what actually travels rather than by how many glyphs it has.
    @Test func `the ceiling is bytes, not characters`() async {
        // Four bytes each, so far fewer characters than the ceiling and more
        // bytes than it.
        let emoji = String(repeating: "🙂", count: Dispatcher.intentCeiling / 4 + 1)

        #expect(emoji.count < Dispatcher.intentCeiling, "the fixture is not testing what it says")
        await #expect(throws: Dispatcher.Failure
            .refused(.oversizedIntent(bytes: emoji.utf8.count,
                                      ceiling: Dispatcher.intentCeiling))) {
            try await dispatcher.dispatch(task: "real work", backend: "helper",
                                          workspace: .unconfined, intent: emoji)
        }
    }

    @Test func `a label at the ceiling is admitted`() async throws {
        let exact = String(repeating: "a", count: Dispatcher.intentCeiling)
        let id = try await dispatcher.dispatch(task: "real work", backend: "helper",
                                               workspace: .unconfined, intent: exact)
        let record = try #require(try await registry.record(id))

        #expect(record.intent == exact, "the ceiling refused a label that is exactly the ceiling")
    }

    // MARK: History

    /// A record written before intents existed has none and never will. The
    /// demand is made of a caller, at the tool — making it of bytes already on
    /// disk would refuse every dispatch on every disk that predates the field.
    @Test func `a dispatch from before labels existed still reads`() async throws {
        let id = try await dispatcher.dispatch(task: "real work", backend: "helper",
                                               workspace: .unconfined)
        let record = try #require(try await registry.record(id))

        #expect(record.intent == nil)
    }
}
