import Foundation
import Logging
import MCP

/// EVERY CALL THIS SERVER HAS ADMITTED AND NOT YET ANSWERED.
///
/// It exists because of one measured defect. `finish` is the tool a worker calls
/// LAST, exactly when its harness is winding down and closing its child servers'
/// stdin — and the SDK dispatches each request into a `Task { }` nothing joins
/// (`Server.swift`), while `waitUntilCompleted()` awaits only the receive loop.
/// So draining the reader and calling `exit(0)` abandoned every handler still
/// running. Eight runs of `finish` with stdin closed immediately after: no reply
/// in 8 of 8, the declaration never written in 7 of 8, and one run that WROTE
/// AND STILL SAID NOTHING. `tell_parent` lost 6 of 6.
///
/// The last of those is the reason a count is not enough and the pairing is by
/// identifier: identical input produced two different outcomes, so a worker
/// could not know which it had got, and neither could its parent.
///
/// **Admitted at the TRANSPORT, answered at the transport.** Counting inside the
/// tool handler is the same race one layer down: the handler's first line runs
/// after the SDK has spawned its task, which is after the receive loop has moved
/// on, which can be after the stream has ended. So a call is admitted the moment
/// its bytes are read and dropped the moment a reply carrying its id is written
/// — which is exactly the property that matters, stated in the terms the harness
/// observes it in.
actor CallsInFlight {
    /// The ids of `tools/call` requests read and not yet replied to.
    private var admitted: Set<String> = []
    /// Whether the reader has gone, so a call that is still waiting on a person
    /// should give up rather than hold this process open for ever.
    private var readerHasGone = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// A call was read off the wire. Called BEFORE the bytes reach the server,
    /// so there is no window in which the request exists and nothing knows.
    func admit(_ id: String) { admitted.insert(id) }

    /// A reply carrying this id went out. Every request the SDK accepts produces
    /// exactly one response — a result or an error — so this pairs even with a
    /// call whose parameters the SDK itself refused before any handler ran.
    func answered(_ id: String) {
        admitted.remove(id)
        if admitted.isEmpty { release() }
    }

    /// Whether a waiting call should stop waiting: the client that would read
    /// its answer has hung up.
    var shouldGiveUp: Bool { readerHasGone }

    /// Wait for every admitted call to be answered, having first told the ones
    /// that are waiting on a person that nobody is listening any more.
    ///
    /// **No ceiling, and none is wanted.** All three tools are bounded by
    /// construction once this flag is set: two are synchronous writes, and
    /// `ask_parent` polls every 250ms and reads it. A ceiling here would be a
    /// second answer to "how long may a reply take" and would put back exactly
    /// the abandoned-call arm this exists to remove.
    /// **The no-ceiling choice was made with the SDK's silent-cancel path in
    /// view, and this says so rather than leaving the next reader to find it.**
    /// `Server.handleRequest` returns `nil` WITHOUT sending a response for a
    /// request cancelled between its registration and its cancellation check
    /// (`Server.swift:800-806` and `832-834`). An id admitted down that path
    /// would never be struck off and this would wait for ever — a worse ending
    /// than the lost reply it replaces. It is left uncapped anyway, on
    /// evidence rather than hope: an independent review drove 612 cancelled
    /// tool calls across 22 runs, `ask_parent` cancelled mid-block among them,
    /// and leaked none. The adjacent path — a `tools/call` arriving before
    /// `initialize` — cannot leak either, because the SDK's default is
    /// `strict: false` and the call is served rather than thrown out.
    ///
    /// If that ever changes, a ceiling here is the wrong fix: it would be a
    /// second answer to "how long may a reply take" and would put back the
    /// abandoned-call arm this type exists to remove. Strike the id off on the
    /// silent path instead.
    func drain() async {
        readerHasGone = true
        guard !admitted.isEmpty else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func release() {
        let held = waiting
        waiting = []
        for continuation in held { continuation.resume() }
    }
}

/// The stdio the child server actually speaks, with the calls on it accounted
/// for.
///
/// A thin wrapper over the SDK's own `StdioTransport`: the bytes, the framing,
/// the non-blocking descriptors and the write loop are all still its. What is
/// added is the bookkeeping either side — a `tools/call` is noted as it is read
/// and struck off as its reply is written — so the server can be made to leave
/// only once it has finished answering.
///
/// **Only `tools/call`.** `initialize` and `ping` are answered by SDK defaults
/// this process cannot hook, and notifications and batches are awaited inline by
/// the receive loop itself, so neither can be the abandoned work. Admitting them
/// would mean holding the process open for replies nothing here is answerable
/// for.
///
/// **Stdout survives stdin's EOF**, which is what makes the whole fix possible:
/// `StdioTransport.readLoop` breaks on EOF and finishes the message stream
/// without clearing `isConnected`, so `send` goes on writing. A transport that
/// closed both would have made "answer before you leave" unachievable, and the
/// honest fix would have been to say so.
actor AnsweringStdioTransport: Transport {
    nonisolated let logger: Logger
    private let inner: StdioTransport
    private let calls: CallsInFlight
    private var forwarded: AsyncThrowingStream<Data, Swift.Error>?

    init(inner: StdioTransport, calls: CallsInFlight) {
        self.inner = inner
        self.calls = calls
        logger = inner.logger
    }

    func connect() async throws { try await inner.connect() }

    func disconnect() async { await inner.disconnect() }

    func send(_ message: Data) async throws {
        // STRUCK OFF AFTER THE BYTES ARE OUT, and this order is load-bearing.
        // Striking off first made the drain finish while the reply was still
        // being written — stdout is non-blocking and `StdioTransport.send`
        // retries around a full pipe — so `exit(0)` landed mid-write and one
        // run in fourteen still lost its answer with the statement already on
        // disk. That is the same "wrote and did not tell you" arm, arriving one
        // layer further along.
        let id = Self.identifier(of: message, requiring: nil)
        do {
            try await inner.send(message)
        } catch {
            // A write that FAILED is still a reply this process is finished
            // with. Holding the id would turn a broken pipe into a drain that
            // never completes, which is a hang where there was a lost message.
            if let id { await calls.answered(id) }
            throw error
        }
        if let id { await calls.answered(id) }
    }

    func receive() -> AsyncThrowingStream<Data, Swift.Error> {
        if let forwarded { return forwarded }
        // The inner stream is fetched INSIDE the pump, because `receive()` is
        // this protocol's one synchronous requirement and the transport it is
        // asked of is an actor. Nothing is lost by it: `StdioTransport` hands
        // back the same stream however late it is asked, and the reader it
        // feeds was started by `connect`.
        let inner = inner
        let calls = calls
        let stream = AsyncThrowingStream<Data, Swift.Error> { continuation in
            let pump = Task {
                do {
                    for try await message in await inner.receive() {
                        // ADMITTED BEFORE IT IS YIELDED. This task is the only
                        // producer, so the note is on the books before the
                        // server has seen the bytes, let alone spawned a task
                        // for them.
                        if let id = Self.identifier(of: message, requiring: "tools/call") {
                            await calls.admit(id)
                        }
                        continuation.yield(message)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in pump.cancel() }
        }
        forwarded = stream
        return stream
    }

    /// The JSON-RPC id in this message, as a stable string, or `nil`.
    ///
    /// `requiring` names the method a message must carry to count — the read
    /// side wants `tools/call` alone, and the write side wants any reply, which
    /// has no method at all. Read with `JSONSerialization` rather than the SDK's
    /// own types because this has to work on a batch, a malformed object and a
    /// notification without an opinion about any of them.
    private static func identifier(of message: Data, requiring method: String?) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: message),
              let fields = object as? [String: Any] else { return nil }
        if let method, fields["method"] as? String != method { return nil }
        if method == nil, fields["method"] != nil { return nil }
        switch fields["id"] {
        case let text as String: return "s:\(text)"
        case let number as NSNumber: return "n:\(number.stringValue)"
        default: return nil
        }
    }
}
