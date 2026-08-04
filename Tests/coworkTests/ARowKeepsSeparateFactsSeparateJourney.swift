//: @use-case:dispatch.enumeration.a_row_keeps_separate_facts_separate
import Foundation
import Testing

/// The journey for `dispatch.enumeration.a_row_keeps_separate_facts_separate`.
///
/// Containment, settlement, persistence and the generation are four different
/// questions, and the fixture that proves it is one row carrying containment
/// `unchecked` together with settlement `complete`: nobody looked for survivors,
/// AND every byte of evidence is in. Collapse the two into one word and a caller
/// either waits for evidence that has already arrived or trusts a check that
/// never happened.
///
/// There is deliberately no `clean` anywhere. ADR 022 clause 11 defines it as
/// the declared discovery mechanisms having run and found no survivor, and this
/// build has no such discovery — so nothing can earn it, and a value that can
/// never be earned is one a reader eventually believes.
///
/// The `unchecked`-with-`complete` pair comes from a REAL dispatch, because it
/// is the ordinary ending of one and a fixture asserting it about itself would
/// prove only that a journey can write JSON. The states no real run produces on
/// demand — a recorded containment fault, an install nothing can vouch for — are
/// planted.
@Suite
struct ARowKeepsSeparateFactsSeparateJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    private func stagedEnvironment() throws -> [String: String] {
        try stage.configured(
            stage.backend("list_journey_talker",
                          running: try stage.script("talker", "printf 'LIST JOURNEY: spoke\\n'")))
    }

    @Test func `a row carries containment unchecked together with settlement complete`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try stagedEnvironment()

        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "LIST JOURNEY: finish quietly",
                          "backend": "list_journey_talker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": replies[2]?.text ?? "", "timeout_seconds": 20]) },
        ], environment: environment)
        let id = try #require(ran[2]).text

        let page = try listedPage(from: environment)
        let row = try #require(page.row(id), "the ended dispatch is not in the listing: \(page.raw)")

        #expect(row["containment"] == "unchecked",
                "closed without being asked — nobody looked for a survivor")
        #expect(row["settlement"] == "complete",
                "and every byte of evidence is in, which is a different question entirely")
        #expect(row["generation"] != nil,
                """
                    the generation is in the row, so `list` and `status` observing different \
                    generations reads as that rather than as a disagreement
                    """)
        #expect(!page.raw.contains("clean"),
                "a value nothing in this build can earn must not be in a row anybody reads")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `containment pending and containment unchecked are different words in a row`()
        throws
    {
        try plant(PlantedRecord(id: plantedIdentifier(1), task: "LIST JOURNEY: still going",
                                state: "running", verdictState: nil, verdictStrength: nil,
                                generation: 2, containment: "pending", settlement: "pending"),
                  under: records)
        try plant(PlantedRecord(id: plantedIdentifier(2), task: "LIST JOURNEY: over and done"),
                  under: records)

        let page = try listedPage(from: try stagedEnvironment())

        #expect(page.row(plantedIdentifier(1))?["containment"] == "pending",
                """
                    nobody has finished with it, so the question is still open — and a \
                    caller waits on this one
                    """)
        #expect(page.row(plantedIdentifier(2))?["containment"] == "unchecked",
                "closed without being asked, which is the one a caller does not wait on")
    }

    @Test func `a containment fault reaches the row rather than stopping at the store`() throws {
        try plant(PlantedRecord(id: plantedIdentifier(3), task: "LIST JOURNEY: something survived",
                                state: "failed", verdictState: "failed",
                                containment: "fault"), under: records)

        let page = try listedPage(from: try stagedEnvironment())
        let row = try #require(page.row(plantedIdentifier(3)), "\(page.raw)")

        #expect(row["containment"] == "fault",
                """
                    the only containment value that means a worker MAY STILL BE RUNNING has \
                    to reach the caller who could act on it
                    """)
        #expect(row["settlement"] != nil,
                "and settlement is still its own field beside it")
        #expect(!page.raw.contains("clean"))
    }

    @Test func `an install nothing can vouch for is not reported as durable`() throws {
        try plant(PlantedRecord(id: plantedIdentifier(4), task: "LIST JOURNEY: proven"),
                  under: records)
        try plant(PlantedRecord(id: plantedIdentifier(5), task: "LIST JOURNEY: unproven",
                                proven: false), under: records)

        let page = try listedPage(from: try stagedEnvironment())

        #expect(page.row(plantedIdentifier(4))?["persistence"] == "committed",
                "a marker vouches for this generation reaching the device")
        #expect(page.row(plantedIdentifier(5))?["persistence"] == "uncertain",
                """
                    and one every reader can see with nothing behind it says so, rather than \
                    being carried by the settlement beside it
                    """)
    }

    @Test func `a row carries the generation the record was installed at`() throws {
        // `generation != nil` was the old check, and a row emitting a constant
        // passed it. The number is the whole point of the field: it is what
        // lets a caller see that `list` and `status` observed DIFFERENT
        // generations rather than that the two disagree.
        try plant(PlantedRecord(id: plantedIdentifier(7), task: "LIST JOURNEY: written once",
                                generation: 3), under: records)
        try plant(PlantedRecord(id: plantedIdentifier(8), task: "LIST JOURNEY: written again",
                                generation: 7), under: records)

        let page = try listedPage(from: try stagedEnvironment())

        #expect(page.row(plantedIdentifier(7))?["generation"] == "3", "\(page.raw)")
        #expect(page.row(plantedIdentifier(8))?["generation"] == "7",
                "two records at different generations read the same in the row: \(page.raw)")
    }

    @Test(arguments: ["persistence_uncertain", "persistence_fault"])
    func `a settlement that is not complete reaches the row in its own words`(settlement: String)
        throws
    {
        // ADR 018 clause 17's whole purpose: settlement carries `pending`,
        // `complete`, `persistence_uncertain` or `persistence_fault` and never
        // disappears behind the terminal verdict, so a waiter resumes with the
        // fault instead of hanging on a record that will never settle. Neither
        // of the two values that say so had ever appeared in a row.
        try plant(PlantedRecord(id: plantedIdentifier(9),
                                task: "LIST JOURNEY: ended, and the evidence did not follow",
                                settlement: settlement), under: records)

        let page = try listedPage(from: try stagedEnvironment())
        let row = try #require(page.row(plantedIdentifier(9)), "\(page.raw)")

        #expect(row["settlement"] == settlement,
                """
                    a settlement a caller must stop waiting on came back as \
                    \(row["settlement"] ?? "nothing at all")
                    """)
        #expect(row["state"] == "succeeded",
                "and the ending that won is untouched by the evidence that never arrived")
        #expect(row["persistence"] == "committed",
                """
                    while what a marker can prove about the write is a separate fact again — \
                    an unsettled record whose bytes are provably on the device
                    """)
    }

    @Test func `a verdict in a row carries the strength of the judgement`() throws {
        try plant(PlantedRecord(id: plantedIdentifier(6), task: "LIST JOURNEY: exited zero"),
                  under: records)

        let page = try listedPage(from: try stagedEnvironment())

        #expect(page.row(plantedIdentifier(6))?["verdict"] == "succeeded (exit_code_only)",
                """
                    read off an exit status, and the row says so — a caller is entitled to \
                    know this is not a worker declaring itself finished: \(page.raw)
                    """)
    }
}
//: @use-case:end dispatch.enumeration.a_row_keeps_separate_facts_separate
