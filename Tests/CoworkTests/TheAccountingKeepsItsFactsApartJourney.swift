//: @use-case:dispatch.output.the_final_accounting_keeps_its_facts_apart
import Foundation
import Testing

/// The journey for `dispatch.output.the_final_accounting_keeps_its_facts_apart`.
///
/// Five runs that a single completeness word would flatten into one answer:
///
/// ```
///   50 MB read to a clean end, 2 MB kept   complete capture, exact prefix loss
///   1 MB kept and then a read fault        usable bytes, unknown completion
///   clean end, and no generation stored    complete knowledge, nothing to read
///   the owner died before sealing          no trustworthy byte account at all
///   a channel that genuinely said nothing  the ONLY run that establishes empty
/// ```
///
/// A caller acts on each of those differently, and a build that reports them
/// with one label will either claim completeness it does not have or invent a
/// capture fault that never happened. The first, third and fifth are here; owner
/// loss is `UnavailableRatherThanEmptyJourney` and the cutoff is
/// `ADescendantHoldingThePipeIsACutoffJourney`, because each needs its own
/// fixture.
@Suite
struct TheAccountingKeepsItsFactsApartJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    /// A worker that says far more than any ring can hold, ending with a line
    /// that has to survive if the tail was kept.
    private var floodWorker: String {
        """
        yes 'OUTPUT JOURNEY: noise that arrived first' | head -c 4000000
        printf 'OUTPUT JOURNEY: the conclusion worth reading\\n'
        """
    }

    private func ran(_ worker: String, named name: String, exiting status: Int = 0) throws
        -> (id: String, environment: [String: String])
    {
        let environment = try stage.configured(
            stage.backend(name, running: try stage.script(name, worker + "\nexit \(status)\n")))
        let replies = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "OUTPUT JOURNEY: account for what you kept", "backend": name,
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 60]) },
        ], environment: environment).replies
        return (identifier(replies[2]), environment)
    }

    @Test func `a truncated channel states what it read, what it kept and what it dropped`() throws {
        #expect(canaryIsAbsent)
        let run = try ran(floodWorker, named: "flood")

        let page = try outputPage(from: run.environment, id: run.id, source: "stdout")
        #expect(page.state == "available", "\(page.summary)")
        #expect(page.end == "eof")
        #expect(page.suffix == "complete", "a clean end is what makes the tail a complete suffix")

        let read = try #require(Int(page.bytesRead ?? ""), "bytes-read: \(page.summary)")
        let kept = try #require(Int(page.bytesRetained ?? ""), "bytes-retained: \(page.summary)")
        let dropped = try #require(Int(page.bytesEvicted ?? ""), "bytes-evicted: \(page.summary)")
        #expect(read > 4_000_000, "the worker wrote four megabytes")
        #expect(kept < read, "and no ring holds all of it")
        #expect(read - kept == dropped, """
        the loss is EXACT at a successful seal — read \(read), kept \(kept), \
        reported \(dropped) dropped
        """)
        #expect(kept > 2000, """
        two thousand bytes is the STATUS budget, and reading past it is the whole reason \
        this tool exists — kept \(kept)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a truncated answer does not change the worker's verdict`() throws {
        // ADR 020 clause 6. Cowork does not rewrite an outcome because it could
        // not retain everything, and a caller must not be able to condition
        // `succeeded` on output availability.
        let kept = try ran(floodWorker, named: "loud", exiting: 3)

        let status = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": kept.id])],
                             environment: kept.environment)
        #expect(try #require(status[2]).text.contains("verdict: failed"),
                "the exit status decided it, and the retention loss did not")

        let page = try outputPage(from: kept.environment, id: kept.id, source: "stdout")
        #expect(page.state == "available", "a failing worker's output survives its failure")
    }

    @Test func `a record from a build that captured nothing is not an empty answer`() throws {
        // The defaulting mistake round 5 named: missing generation data read as
        // "empty", inventing an end-of-file and a zero byte count for a record
        // that never had either. A caller would conclude the worker said nothing.
        let environment = try stage.configured(
            stage.backend("planted", running: try stage.script("planted", "exit 0")))
        let id = try plant(PlantedRecord(id: plantedIdentifier(1),
                                         task: "OUTPUT JOURNEY: written by an older build"),
                           under: records)

        let page = try outputPage(from: environment, id: id, source: "stdout")
        #expect(page.state == "legacy_not_captured", "\(page.summary)")
        #expect(page.end == nil, "nothing observed how that channel ended")
        #expect(page.bytesRetained == nil, "and a zero here would be a count nobody took")
        #expect(page.bytes == nil)
    }
}
//: @use-case:end dispatch.output.the_final_accounting_keeps_its_facts_apart
