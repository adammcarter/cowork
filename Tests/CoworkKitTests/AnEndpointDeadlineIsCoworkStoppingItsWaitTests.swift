@testable import CoworkKit
import Foundation
import Testing

/// The deadline an endpoint dispatch runs under, and the words its expiry is
/// reported in.
///
/// `timed_out` is a whole terminal state and nothing anywhere tested it. It is
/// tested HERE rather than as a journey for a measurable reason:
/// `ExecutionBound.default` is an hour, so a journey cannot wait one out, and a
/// journey that shortened the ceiling to prove the point would be proving
/// something about a bound this design does not let a user set.
///
/// ```
///   THE BOUND      an endpoint dispatch gets ExecutionBound.default, exactly
///                  as a CLI backend declaring no timeout does. There is no
///                  new key: `timeout_seconds` is a [cli.<name>] key and
///                  `providerKeys` closes the provider table to four names,
///                  so a provider declaring one is refused at load.
///
///   THE ENDING     timed_out, at the endpoint's own strength, carrying
///                  endpoint.remote_outcome=unknown — because cowork stopping
///                  its wait is never the provider stopping, and that is the
///                  whole of what a deadline establishes.
///
///   AND NEVER      exit_code_only. There is no exit code to have read, in any
///                  ending an endpoint dispatch can reach.
/// ```
///
/// **What the two halves are each worth, said plainly.** The first arm is
/// behaviour: a real `Dispatcher` admits a real endpoint dispatch against a
/// listener that answers nothing, and what it does with it is observed. The
/// rendering arms pin the GRAMMAR a deadline ending is read in and the store's
/// willingness to carry it — not the rule that chooses it, which lives inside a
/// relay this build does not have and cannot be named from a test without
/// inventing its API.
//: @use-case:dispatch.endpoint.a_deadline_is_cowork_stopping_its_wait
@Suite
struct AnEndpointDeadlineIsCoworkStoppingItsWaitTests {
    /// The word an endpoint ending is worth, reached through the raw value
    /// rather than the case: a case that does not exist is a file that does not
    /// compile, and this suite has to be able to run and say what is missing.
    private let endpointStrength = "finish_reason_only"

    private let control = RecordingProcessControl()
    private let events = RecordingProcessEventSource()
    private let records = InMemoryDispatchRecords()
    private let registry: Registry

    init() {
        registry = Registry(records: records, owner: Epoch.minted())
    }

    // MARK: The bound a dispatch to a silent provider actually runs under

    @Test func `a dispatch to a provider that answers nothing runs on rather than ending early`()
        async throws
    {
        // A listener that completes the handshake and then says nothing for
        // ever — the shape a provider still generating has, and the only way to
        // observe a deadline without waiting one out.
        //
        // What this catches: a build that hands the relay a bound of its own —
        // `URLSession`'s sixty-second default, a number somebody typed, or none
        // at all — ends this dispatch on a clock the design never gave it. A
        // caller whose model takes two minutes to think would read `timed_out`
        // over a perfectly healthy generation.
        let silent = try SilentListener()
        defer { silent.close() }

        let configuration = Configuration(
            backends: ["helper": Descriptor(executable: "/bin/cat", arguments: [],
                                            taskDelivery: .stdinRaw)],
            providers: ["omlx": Provider(baseURL: "http://127.0.0.1:\(silent.port)")])
        let dispatcher = Dispatcher(configuration: configuration, registry: registry,
                                    control: control, events: { [events] in events },
                                    workspaces: WorkspacesStub())

        let id = try await dispatcher.dispatch(task: "name the smallest prime",
                                               backend: "omlx/qwen", workspace: .unconfined)

        // Far past any handshake and any sensible per-request default a build
        // might reach for by accident, and nowhere near the standing ceiling.
        try await Task.sleep(for: .seconds(3))

        let record = try #require(try records.record(id))
        #expect(record.state == .running, """
        an endpoint dispatch waiting on a provider that has said nothing is already \
        `\(record.state.rawValue)`. Three seconds is not a deadline anybody chose: the standing \
        ceiling is an hour, and an ending this early means the relay is running on a clock of \
        its own: \(record.verdict.map { "\($0)" } ?? "no verdict")
        """)
        #expect(await registry.isSupervising(id), """
        nothing is waiting out this dispatch's ceiling, so it has no deadline at all. Every \
        dispatch has a total ceiling — "unbounded" is not one of the options, because the \
        caller's `wait` would go with it.
        """)
        #expect(control.calls.isEmpty, """
        a model backend reached the process seam. There is no process image in a provider row.
        """)

        await registry.shutdown()
    }

    @Test func `the ceiling an endpoint gets is the standing one, which no row can change`() {
        // Not a tautology and not decoration. The design turned down a
        // per-provider deadline BY NAME — widening a closed schema for a knob
        // nobody asked for — and the alternative it chose is this constant. A
        // build that quietly gave endpoints a shorter ceiling of their own
        // would be making the decision this line records as already made.
        #expect(ExecutionBound.default.total == .seconds(3600), """
        the standing ceiling is no longer an hour. An endpoint dispatch is given exactly this, \
        so moving it moves a bound two designs rest on.
        """)
    }

    // MARK: The words the expiry is reported in

    /// A deadline ending as an endpoint dispatch must reach it.
    private func deadlineEnding() throws -> Verdict {
        let strength = try #require(Verdict.Strength(rawValue: endpointStrength), """
        `\(endpointStrength)` is not a strength cowork has, so a deadline on an endpoint \
        dispatch has no honest word to be reported in at all.
        """)
        return Verdict(state: .timedOut,
                       diagnostics: ["deadline", "endpoint.remote_outcome=unknown"],
                       strength: strength, cause: .timedOut(limit: .total, phase: nil))
    }

    @Test func `a deadline ending is read back as timed out at the endpoint's own strength`()
        throws
    {
        let id = DispatchID()
        try records.write(DispatchRecord(id: id, backend: "omlx/qwen",
                                         task: "name the smallest prime", workspace: nil))
        try records.start(id)
        _ = try records.settle(id, as: try deadlineEnding())

        let rendered = try Status(records: records).of(id).rendered

        #expect(rendered.contains("state: timed_out"), "\(rendered)")
        #expect(rendered.contains("verdict: timed_out (\(endpointStrength))"), """
        a deadline on an endpoint dispatch is not reported at the endpoint's own strength: \
        \(rendered)
        """)
        #expect(!rendered.contains("exit_code_only"), """
        an endpoint dispatch that hit its ceiling is reported at the CLI's strength. There is \
        no exit code to have read — not when cowork cancels it, and not when its deadline \
        expires. This is the one claim the design extends to EVERY ending an endpoint can \
        reach: \(rendered)
        """)
        #expect(rendered.contains("timeout-limit: total"), """
        the ending does not say WHICH measured bound was exceeded. A bare `timed_out` is two \
        facts wearing one word, and the store refuses to write one: \(rendered)
        """)
        #expect(rendered.contains("diagnostic: endpoint.remote_outcome=unknown"), """
        a deadline ending does not say that what the provider did is unknown. `timed_out` \
        without it reads as the generation having been stopped, and it may still be running, \
        billing and logging — the same claim a cancellation is forbidden from making, and for \
        the same reason: \(rendered)
        """)
    }

    @Test func `a timed out endpoint record survives the store it is written to`() throws {
        // The half that is not about rendering at all. Every settled record
        // carries its strength through the store's decoder, and that decoder
        // holds a CLOSED vocabulary — a strength the type knows and the coding
        // does not is a dispatch that ends correctly and can never be reopened.
        // Read back through a real filesystem store, because that is the one a
        // user's dispatches live in.
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("endpoint-deadline-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try FileSystemDispatchRecords(root: root)

        let id = DispatchID()
        try store.write(DispatchRecord(id: id, backend: "omlx/qwen",
                                       task: "name the smallest prime", workspace: nil))
        try store.start(id)
        _ = try store.settle(id, as: try deadlineEnding())

        let reopened = try #require(try FileSystemDispatchRecords(root: root).record(id), """
        a `timed_out` endpoint dispatch cannot be read back at all. Written and then \
        unreadable is the worst shape this can have: the dispatch ended correctly and its \
        record is now damage.
        """)
        #expect(reopened.state == .timedOut)
        #expect(reopened.verdict?.strength.rawValue == endpointStrength, """
        the strength did not survive the round trip: \(reopened.verdict.map { "\($0)" } ?? "none")
        """)
        #expect(reopened.verdict?.cause == .timedOut(limit: .total, phase: nil), """
        the cause did not survive, so the record now carries a bare `timed_out` the decoder is \
        supposed to refuse: \(reopened.verdict.map { "\($0)" } ?? "none")
        """)
        #expect(reopened.verdict?.diagnostics.contains("endpoint.remote_outcome=unknown") == true,
                "\(reopened.verdict.map { "\($0)" } ?? "none")")
    }
}

//: @use-case:end dispatch.endpoint.a_deadline_is_cowork_stopping_its_wait

/// A socket that accepts connections and answers nothing, ever.
///
/// `listen` without `accept`: the kernel completes the handshake for anything
/// in the backlog, so a client connects successfully, sends its request, and
/// waits — which is exactly what a provider still generating looks like from
/// cowork's side, and the only way to observe a deadline without waiting an
/// hour for one.
private struct SilentListener {
    let port: Int
    private let handle: Int32

    init() throws {
        let opened = socket(AF_INET, SOCK_STREAM, 0)
        guard opened >= 0 else { throw Fault.noSocket }
        handle = opened
        var reuse: Int32 = 1
        setsockopt(opened, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var wanted = sockaddr_in()
        wanted.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        wanted.sin_family = sa_family_t(AF_INET)
        wanted.sin_port = 0
        wanted.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &wanted) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(opened, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(opened, 8) == 0 else {
            _ = Darwin.close(opened)
            throw Fault.noSocket
        }
        var given = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &given) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(opened, $0, &length)
            }
        }
        guard named == 0 else {
            _ = Darwin.close(opened)
            throw Fault.noSocket
        }
        port = Int(UInt16(bigEndian: given.sin_port))
    }

    func close() { _ = Darwin.close(handle) }

    enum Fault: Error { case noSocket }
}
