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
    private let control = RecordingProcessControl()
    private let events = RecordingProcessEventSource()

    /// Run one dispatch that says these bytes on each channel and then ends.
    ///
    /// The bytes are OFFERED rather than declared: what a run produced is no
    /// longer something a double can be told to report, because the transcript
    /// is assembled from what actually arrived on the worker's descriptors.
    /// Offering them is therefore the closest thing to a worker writing them,
    /// and it exercises the same assembly a real one would.
    private func dispatched(
        saying output: Data = Data(),
        andOnStandardError errors: Data = Data(),
        into records: DispatchRecords
    ) async throws -> DispatchID {
        let registry = Registry(records: records, owner: Epoch.minted())
        let dispatcher = Dispatcher(configuration: Configuration(backends: ["helper": helper]),
                                    registry: registry, control: control,
                                    events: { [events] in events },
                                    workspaces: WorkspacesStub())
        let id = try await dispatcher.dispatch(task: "work", backend: "helper",
                                               workspace: .unconfined)
        // Armed by the spawn, stdout first and stderr second — which is the
        // only thing that says which channel is which from out here.
        let channels = events.armedDescriptors
        if !output.isEmpty { events.offer(output, on: channels[0]) }
        if !errors.isEmpty { events.offer(errors, on: channels[1]) }
        control.markExited(control.lastSpawned, status: 0)
        events.release()
        _ = await registry.wait(id, for: .seconds(10))
        return id
    }

    // MARK: The answer survives the dispatch

    @Test func `a settled record carries what the worker said`() async throws {
        let records = DispatchRecordsSpy()
        let id = try await dispatched(saying: Data("READY".utf8), into: records)

        #expect(try #require(try records.record(id)).output?.standardOutput.text == "READY")
    }

    @Test func `keeps the two channels apart rather than inventing one transcript`() async throws {
        // ADR 020 clause 2. A worker's progress chatter on stderr and its
        // answer on stdout are different evidence; merging them makes the
        // answer unfindable and invents an interleaving cowork never observed.
        let records = DispatchRecordsSpy()
        let id = try await dispatched(saying: Data("the answer".utf8),
                                      andOnStandardError: Data("loading model...".utf8),
                                      into: records)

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

    @Test func `says how much was dropped rather than presenting the tail as everything`() async throws {
        let records = DispatchRecordsSpy()
        let id = try await dispatched(
            saying: Data(repeating: UInt8(ascii: "x"), count: Transcript.budget + 40_000),
            into: records)

        let output = try #require(try records.record(id)?.output)
        #expect(output.standardOutput.droppedBytes == 40_000)
        #expect(!output.isComplete, "and the caller can see that at a glance")
    }

    @Test func `a truncated answer is still a successful job`() async throws {
        // ADR 020 clause 6. Cowork does not rewrite a worker's verdict because
        // it could not retain the whole answer — those are separate facts and
        // conflating them would report working jobs as broken.
        let records = DispatchRecordsSpy()
        let id = try await dispatched(
            saying: Data(repeating: UInt8(ascii: "x"), count: Transcript.budget + 9_000),
            into: records)

        let record = try #require(try records.record(id))
        #expect(record.state == .succeeded)
        #expect(record.output?.isComplete == false)
    }

    @Test func `output that was not text says so instead of pretending`() async throws {
        // A lone continuation byte: not valid UTF-8 in any position.
        let records = DispatchRecordsSpy()
        let id = try await dispatched(saying: Data([0x68, 0x69, 0xFF, 0xFE]), into: records)

        #expect(try #require(try records.record(id)?.output).standardOutput.isValidText == false)
    }

    // MARK: What status now honestly reports

    @Test func `status stops claiming output is pending once it has been kept`() async throws {
        // This was a constant. `outputSettlement` reported `.pending`
        // unconditionally, because nothing was ever going to settle it — an
        // honest placeholder that is now an answerable question.
        let records = DispatchRecordsSpy()
        let id = try await dispatched(saying: Data("READY".utf8), into: records)

        #expect(try Status(records: records).of(id).outputSettlement == .complete)
    }

    @Test func `a dispatch still running reports its output pending`() throws {
        let records = DispatchRecordsSpy()
        let record = DispatchRecord(id: DispatchID(), backend: "helper",
                                    task: "work", workspace: nil)
        try records.write(record)

        #expect(try Status(records: records).of(record.id).outputSettlement == .pending)
    }

    @Test func `the rendered status carries the answer, not just the fact of one`() async throws {
        // The whole point, at the surface a caller actually reads.
        let records = DispatchRecordsSpy()
        let id = try await dispatched(saying: Data("READY".utf8),
                                      andOnStandardError: Data("a warning".utf8),
                                      into: records)

        let rendered = try Status(records: records).of(id).rendered
        #expect(rendered.contains("READY"))
        #expect(rendered.contains("a warning"))
        #expect(rendered.contains("output: complete"))
    }
}
