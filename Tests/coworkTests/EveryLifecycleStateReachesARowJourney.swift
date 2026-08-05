//: @use-case:dispatch.enumeration.every_recorded_lifecycle_state_reaches_a_row
import Foundation
import Testing

/// The journey for
/// `dispatch.enumeration.every_recorded_lifecycle_state_reaches_a_row`.
///
/// Between them, the other enumeration journeys put four states in a row:
/// `running`, `succeeded`, `failed` and `cancelled`. The rest of ADR 018
/// clause 1's lifecycle — `queued`, `launching`, `timed_out`, `needs_input`
/// and `blocked` — appears in no row anywhere, so a build that answered every
/// one of them with the nearest word it did handle would pass the whole
/// deliverable.
///
/// **`launching` is the one that matters most.** ADR 018 clause 14 gives it its
/// own case precisely because recovery must PRESERVE its uncertainty: a
/// `launching` record may mean nothing was spawned, that a worker is running,
/// that one has already finished, or that the spawn failed, and cowork cannot
/// tell which. A row that collapses it into `running` claims a worker exists;
/// one that collapses it into `queued` claims nothing holds the task. Both
/// decide, on no evidence, whether a live process is being left unmanaged —
/// and the state exists to refuse exactly that.
///
/// Planted, because most of these states cannot be produced on demand: this
/// build reaches `timed_out`, `needs_input` and `blocked` only through
/// machinery that is not wired up yet, and `queued` and `launching` are windows
/// measured in the milliseconds between two calls. What is under test is what a
/// READER does with a record that says one of them, and the store is a
/// documented read surface.
@Suite
struct EveryLifecycleStateReachesARowJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    /// The states nothing has ended yet. A record in one of these carries no
    /// verdict, because nothing has decided anything about it.
    private static let live = ["queued", "launching", "running"]

    /// Of ADR 018 clause 1's six terminal states, the two reached ONLY by a
    /// structured worker declaration — which is why their verdicts are the ones
    /// carrying `declared` rather than an exit status somebody read a meaning
    /// into. The other four are `succeeded`, `failed`, `cancelled` and
    /// `timed_out`, and anything not `live` below is one of the six.
    private static let declaredEndings = ["needs_input", "blocked"]

    private func stagedEnvironment() throws -> [String: String] {
        try stage.configured(
            stage.backend("list_journey_talker",
                          running: try stage.script("talker", "printf 'LIST JOURNEY: spoke\\n'")))
    }

    /// One record in the state named, at the rank named.
    private func plantRecord(_ state: String, at rank: Int) throws {
        if Self.live.contains(state) {
            try plant(PlantedRecord(id: plantedIdentifier(rank),
                                    task: "LIST JOURNEY: recorded \(state)",
                                    state: state, verdictState: nil, verdictStrength: nil,
                                    generation: 1, containment: "pending", settlement: "pending"),
                      under: records)
        } else {
            // Two of the six endings cannot be written down bare, so a fixture
            // for them names its cause. `timed_out` says which of the three
            // measured bounds expired; `cancelled` says whose ending it was.
            // That is the rule working rather than a fixture inconvenience —
            // the word alone was two facts, and a row reading `timed_out`
            // could not say whether a worker wedged or a person was slow.
            //
            // `input_wait` needs no phase, and deliberately: a phase belongs
            // to the per-turn limit and to nothing else, so naming one here
            // would put back the distinction the phase exists to draw.
            try plant(PlantedRecord(id: plantedIdentifier(rank),
                                    task: "LIST JOURNEY: recorded \(state)",
                                    state: state, verdictState: state,
                                    verdictStrength: Self.declaredEndings.contains(state)
                                        ? "declared" : "exit_code_only",
                                    timeoutLimit: state == "timed_out" ? "input_wait" : nil,
                                    cancellationCause: state == "cancelled"
                                        ? "caller_requested" : nil,
                                    generation: 1),
                      under: records)
        }
    }

    @Test(arguments: ["queued", "launching", "running", "succeeded", "failed", "cancelled",
                      "timed_out", "needs_input", "blocked"])
    func `a row says the state the record is in and never the nearest one it handles`(
        state: String
    ) throws {
        try plantRecord(state, at: 1)

        let page = try listedPage(from: try stagedEnvironment())
        let row = try #require(page.row(plantedIdentifier(1)),
                               "a record recorded \(state) is not in the listing: \(page.raw)")

        #expect(row["state"] == state,
                "a record recorded \(state) reads \(row["state"] ?? "nothing") in the row")
        #expect(row["error"] == nil,
                "\(state) is a state a record may be in, not damage: \(row.fields)")
    }

    @Test func `launching is its own word and is never read as queued or running`() throws {
        // All three at once, because the failure this catches is a collapse
        // rather than an omission: a row that answers `launching` with either
        // neighbour is indistinguishable from a correct one until the neighbour
        // is in the same listing to be told apart from.
        for (rank, state) in Self.live.enumerated() {
            try plantRecord(state, at: rank + 1)
        }

        let page = try listedPage(from: try stagedEnvironment())

        #expect(page.row(plantedIdentifier(1))?["state"] == "queued",
                "the record exists and nothing has been handed the task: \(page.raw)")
        #expect(page.row(plantedIdentifier(2))?["state"] == "launching",
                """
                    a launch was authorised and nobody knows what came of it. Read as \
                    `running` this row claims a worker exists; read as `queued` it claims \
                    nothing holds the task. ADR 018 clause 14 exists so that recovery \
                    preserves the uncertainty instead of guessing: \(page.raw)
                    """)
        #expect(page.row(plantedIdentifier(3))?["state"] == "running")
        #expect(Set(page.rows.compactMap { $0["state"] }) == Set(Self.live),
                "the three live states did not come back as three different words: \(page.raw)")
    }

    @Test(arguments: ["needs_input", "blocked"])
    func `an ending only a worker can declare carries the strength that says so`(
        ending: String
    ) throws {
        // ADR 018 clause 12: no natural-language inference adds states. These
        // two are reachable only through the declaration channel, so a row
        // reporting one off an exit status would be attesting a declaration
        // nobody made.
        try plantRecord(ending, at: 1)

        let page = try listedPage(from: try stagedEnvironment())

        #expect(page.row(plantedIdentifier(1))?["verdict"] == "\(ending) (declared)",
                """
                    the worker said this in a protocol cowork reads, and a row that loses \
                    the strength loses the difference between that and a guess: \(page.raw)
                    """)
    }
}
//: @use-case:end dispatch.enumeration.every_recorded_lifecycle_state_reaches_a_row
