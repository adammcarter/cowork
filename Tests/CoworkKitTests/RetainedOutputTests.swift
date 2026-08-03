@testable import CoworkKit
import Foundation
import Testing

/// What the worker actually said, kept.
///
/// Until now cowork captured a worker's output, turned it into a verdict, and
/// threw the text away. A caller could learn WHETHER a job worked and never
/// what it produced — which makes the tool useless for the thing it exists to
/// do: hand work to an agent and read its answer.
///
/// ADR 020 clause 2: the channels stay separate rather than being flattened
/// into one invented transcript. Clause 5: no retention loss is silent.
/// Clause 6: a worker's outcome and its output's completeness are independent
/// facts, and the caller sees both.
@Suite
struct RetainedOutputTests {

    private let helper = Descriptor(executable: "/bin/cat", arguments: [], taskDelivery: .stdinRaw)

    private func dispatcher(
        producing run: CompletedRun,
        into records: DispatchRecords
    ) -> Dispatcher {
        Dispatcher(configuration: Configuration(backends: ["helper": helper]),
                   records: records, spawner: SpawnerSpy(produces: run),
                   workspaces: WorkspacesStub())
    }

    // MARK: The answer survives the dispatch

    @Test func `a settled record carries what the worker said`() throws {
        let records = DispatchRecordsSpy()
        let id = try dispatcher(
            producing: CompletedRun(exitStatus: 0,
                                    standardOutput: Transcript(text: "READY")),
            into: records)
            .dispatch(task: "work", backend: "helper", workspace: .unconfined)

        #expect(try #require(try records.record(id)).output?.standardOutput.text == "READY")
    }

    @Test func `keeps the two channels apart rather than inventing one transcript`() throws {
        // ADR 020 clause 2. A worker's progress chatter on stderr and its
        // answer on stdout are different evidence; merging them makes the
        // answer unfindable and invents an interleaving cowork never observed.
        let records = DispatchRecordsSpy()
        let id = try dispatcher(
            producing: CompletedRun(exitStatus: 0,
                                    standardOutput: Transcript(text: "the answer"),
                                    standardError: Transcript(text: "loading model...")),
            into: records)
            .dispatch(task: "work", backend: "helper", workspace: .unconfined)

        let output = try #require(try records.record(id)?.output)
        #expect(output.standardOutput.text == "the answer")
        #expect(output.standardError.text == "loading model...")
    }

    @Test func `a record that has not finished has no output yet`() {
        // Not empty output — none. A caller polling a live dispatch must be
        // able to tell "it has said nothing" from "it is not finished".
        let record = DispatchRecord(id: DispatchID(), backend: "helper",
                                    task: "work", workspace: nil)

        #expect(record.output == nil)
        #expect(record.state == .queued, "born queued — it has not run yet, let alone spoken")
    }

    // MARK: Loss is never silent — clause 5

    @Test func `says how much was dropped rather than presenting the tail as everything`() throws {
        let records = DispatchRecordsSpy()
        let id = try dispatcher(
            producing: CompletedRun(exitStatus: 0,
                                    standardOutput: Transcript(text: "the end of it",
                                                               droppedBytes: 40_000)),
            into: records)
            .dispatch(task: "work", backend: "helper", workspace: .unconfined)

        let output = try #require(try records.record(id)?.output)
        #expect(output.standardOutput.droppedBytes == 40_000)
        #expect(!output.isComplete, "and the caller can see that at a glance")
    }

    @Test func `a truncated answer is still a successful job`() throws {
        // ADR 020 clause 6. Cowork does not rewrite a worker's verdict because
        // it could not retain the whole answer — those are separate facts and
        // conflating them would report working jobs as broken.
        let records = DispatchRecordsSpy()
        let id = try dispatcher(
            producing: CompletedRun(exitStatus: 0,
                                    standardOutput: Transcript(text: "tail",
                                                               droppedBytes: 9_000)),
            into: records)
            .dispatch(task: "work", backend: "helper", workspace: .unconfined)

        let record = try #require(try records.record(id))
        #expect(record.state == .succeeded)
        #expect(record.output?.isComplete == false)
    }

    @Test func `output that was not text says so instead of pretending`() throws {
        let records = DispatchRecordsSpy()
        let id = try dispatcher(
            producing: CompletedRun(exitStatus: 0,
                                    standardOutput: Transcript(text: "\u{FFFD}\u{FFFD}",
                                                               isValidText: false)),
            into: records)
            .dispatch(task: "work", backend: "helper", workspace: .unconfined)

        #expect(try #require(try records.record(id)?.output).standardOutput.isValidText == false)
    }

    // MARK: What status now honestly reports

    @Test func `status stops claiming output is pending once it has been kept`() throws {
        // This was a constant. `outputSettlement` reported `.pending`
        // unconditionally, because nothing was ever going to settle it — an
        // honest placeholder that is now an answerable question.
        let records = DispatchRecordsSpy()
        let id = try dispatcher(
            producing: CompletedRun(exitStatus: 0, standardOutput: Transcript(text: "READY")),
            into: records)
            .dispatch(task: "work", backend: "helper", workspace: .unconfined)

        #expect(try Status(records: records).of(id).outputSettlement == .complete)
    }

    @Test func `a dispatch still running reports its output pending`() throws {
        let records = DispatchRecordsSpy()
        let record = DispatchRecord(id: DispatchID(), backend: "helper",
                                    task: "work", workspace: nil)
        try records.write(record)

        #expect(try Status(records: records).of(record.id).outputSettlement == .pending)
    }

    @Test func `the rendered status carries the answer, not just the fact of one`() throws {
        // The whole point, at the surface a caller actually reads.
        let records = DispatchRecordsSpy()
        let id = try dispatcher(
            producing: CompletedRun(exitStatus: 0,
                                    standardOutput: Transcript(text: "READY"),
                                    standardError: Transcript(text: "a warning")),
            into: records)
            .dispatch(task: "work", backend: "helper", workspace: .unconfined)

        let rendered = try Status(records: records).of(id).rendered
        #expect(rendered.contains("READY"))
        #expect(rendered.contains("a warning"))
        #expect(rendered.contains("output: complete"))
    }
}
