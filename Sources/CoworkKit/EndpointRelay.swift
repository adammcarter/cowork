import Foundation

/// One `provider/model` dispatch, whole: one chat request to the provider's
/// configured base URL, one bounded answer, and the evidence either produced.
///
/// ```
///   POST <base_url>/v1/chat/completions   the dialect's own path
///   Authorization: Bearer <credential>    only where the provider declares one
///   {"model": "<model>",                  the MODEL alone. never provider/model —
///    "messages": [{"role": "user",        the provider is the host, not part of
///                  "content": "<task>"}]} the name it knows itself by
///   no streaming                          the request must not ask for what
///                                         this build cannot read
///   exactly one request                   no retry. a second attempt would put
///                                         the user's task on the wire twice
/// ```
///
/// **A streaming receive, forced rather than preferred.** Two of the rules this
/// relay has to keep are unreachable through `URLSession.data(for:)`: an
/// interrupted body comes back as `-1005` having discarded everything that
/// arrived, and there is no point at which delivered bytes can be counted
/// before they are all in memory. A delegate is what makes a partial body
/// retainable and the ingress bound enforceable — and it is also the only place
/// a redirect can be refused rather than followed, which matters because
/// following one replays the caller's task, and their credential, to a host the
/// configuration never named.
///
/// It decides nothing about the DISPATCH. It produces an outcome; whether that
/// outcome becomes the dispatch's ending is the registry's to arbitrate, and a
/// response landing after a cancellation is retained beneath the ending that
/// stood rather than promoted over it.
final class EndpointRelay: Sendable {

    /// What one relay came to: how cowork judged the response, what it kept,
    /// and how the receive ended.
    struct Outcome: Sendable {
        /// The ending this response amounts to, weighed against nothing else.
        /// It is a CLAIM and not a decision — see `Registry.observed`.
        let verdict: Verdict
        /// The bounded text view a `status` carries.
        let output: RetainedOutput
        /// Both channels frozen, for the seal.
        let captured: CapturedOutput
        /// Whether the response body was seen to end.
        let sawEOF: SawEOF
        /// Usage evidence the transport observed for this response. Always set
        /// for a finished receive: either counts read from a validated
        /// completion, or an explicit `not_reported` saying why none were.
        let usage: UsageEvidence
    }

    /// The most a response may DELIVER, counted as bytes arrive, including an
    /// error body and including post-decompression bytes.
    ///
    /// A constant and not a configuration key, for the reason the design gives:
    /// it exists so that nothing unbounded ever reaches the JSON decoder, and
    /// what it is set to is not a decision a user has asked to make. An answer
    /// larger than this is not one a caller was going to read, and the
    /// retention ceiling would cut it anyway.
    ///
    /// It is NOT the retention ceiling, and conflating the two was a real gap.
    /// The `CapturedOutput` ceiling decides what is KEPT after bytes have
    /// arrived; it cannot stop them arriving, so a body that is chunked,
    /// oversized, or small-but-compressed to expand enormously would be
    /// buffered in full and decoded before any truncation code ran.
    static let ingressBytes = 8 << 20

    /// The receive itself, which is what `stopWaiting` reaches.
    private let receive: Receive
    /// The one answer this relay will ever produce. A task rather than a
    /// hand-rolled promise: several things await this outcome — the driver that
    /// reports it, a deadline that stopped it, a shutdown that is leaving — and
    /// a task's value is readable by all of them and computed once.
    private let work: Task<Outcome, Never>

    /// Send `request` and begin receiving. The request goes out as this is
    /// constructed, so nothing builds one it does not mean to send.
    ///
    /// `ringBytes` is the retention ceiling for one channel. Zero is capture
    /// off, and it is the same zero the record already says out loud.
    ///
    /// `redacting` carries what cowork resolved and PRESENTED to this provider.
    /// A provider that says the key back is the ordinary case rather than an
    /// exotic one — an authentication failure quoting the presented token, a
    /// gateway reflecting its headers, a model asked to repeat its instructions
    /// — and every one of those lands the value in a body cowork retains.
    init(sending request: URLRequest, retaining ringBytes: Int,
         redacting: CredentialRedaction = .none) {
        let receive = Receive(request: request, ringBytes: ringBytes, redacting: redacting)
        self.receive = receive
        work = Task { await receive.perform() }
    }

    /// What a receive established, before anybody decided what it means.
    ///
    /// Transport evidence and nothing else. `oversize` is kept apart from
    /// `faultCode` because cowork cancels its own receive at the ingress bound
    /// and the cancellation that follows is cowork's, not the provider's —
    /// reporting it as a transport fault would name the wrong actor.
    struct Received: Sendable {
        let status: Int?
        let body: Data
        let oversize: Bool
        let faultCode: Int?

        /// True only where an HTTP response arrived and nothing went wrong
        /// underneath it. A status seen in the headers of a body that was then
        /// cut is NOT a complete response, which is why the fault is checked
        /// rather than only the status.
        var completed: Bool { status != nil && faultCode == nil && !oversize }
    }

    /// Send `request`, and answer with what the wire established — no dialect,
    /// no judgement. The same receive the chat path uses, so the ingress bound,
    /// the redirect refusal and the timeouts come with it.
    static func received(sending request: URLRequest) async -> Received {
        await Receive(request: request, ringBytes: 0).receive()
    }

    /// Stop waiting for this response.
    ///
    /// It cancels the RECEIVE and never the provider: an HTTP request that may
    /// already have left the machine cannot be retracted by cancelling its
    /// client-side handle, and nothing here claims otherwise. Whatever had
    /// arrived by the time this lands is still this dispatch's transcript.
    func stopWaiting() {
        receive.stop()
    }

    /// The outcome, once the receive has settled. Awaitable more than once and
    /// computed exactly once.
    func settled() async -> Outcome {
        await work.value
    }

    // MARK: The request

    /// The request a dispatch to `model` on `provider` sends, or why one could
    /// not be built.
    ///
    /// `credential` is the value RESOLVED AT ADMISSION and nothing looser.
    /// Resolving it here as well would be two different questions wearing one
    /// answer: the gate a caller was refused by and the secret the wire
    /// actually carried could then differ.
    /// `standing` is the caller's standing prose, or `nil` where they gave
    /// none. The endpoint carrier needs no configuration knob and writes no
    /// file: cowork owns the message list, so the prose rides on every request
    /// the dialect encodes — a claim about what cowork SENT, and never one
    /// about what the model did with it.
    static func request(to provider: Provider, model: String, task: String,
                        standing: String? = nil,
                        credential: String?, bound: ExecutionBound) -> Built {
        guard let path = provider.chatPath else {
            return .unbuildable("the provider declares no chat path and its dialect has none")
        }
        let base = provider.baseURL.hasSuffix("/") ? String(provider.baseURL.dropLast())
            : provider.baseURL
        let leaf = path.hasPrefix("/") ? String(path.dropFirst()) : path
        // Joined as text rather than through `appendingPathComponent`, so what
        // goes on the wire is exactly what the two configured strings say. A
        // path component API decides about trailing slashes and percent
        // encoding on cowork's behalf, and a base URL is a free string somebody
        // wrote in a file.
        guard let url = URL(string: "\(base)/\(leaf)") else {
            return .unbuildable("`\(provider.baseURL)` and `\(path)` do not make a URL")
        }
        // The MODEL alone. `omlx/qwen` is cowork's own addressing scheme and
        // means nothing to the server it is sent to.
        //
        // The standing prose goes in FIRST and as a `system` message, which is
        // what the dialect has for rules that hold for the whole exchange. It
        // travels verbatim beside the task rather than folded into it: a task
        // with rules glued to the front is a task nobody can read back, and
        // this build does not reformat what it carries.
        var messages: [[String: Any]] = []
        if let standing {
            messages.append(["role": "system", "content": standing])
        }
        messages.append(["role": "user", "content": task])
        let payload: [String: Any] = ["model": model, "messages": messages]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
            return .unbuildable("the task could not be carried as JSON")
        }
        // The dispatch's own bound, handed to the loading system so it cannot
        // impose one of its own. `URLSession`'s default is sixty seconds, and a
        // caller whose model takes two minutes to think would read a timeout
        // over a perfectly healthy generation.
        //
        // With NO declared bound this still has to put a number here, and that
        // is a transport requirement rather than a cowork bound: `URLRequest`
        // takes a `TimeInterval` and reads anything <= 0 as "use the sixty
        // second default", so an honest zero would silently reinstate exactly
        // the ceiling this build removed. A year is the shape of "effectively
        // unbounded" that this API can actually express — nothing reads it as a
        // limit anybody chose, and no `timed_out` verdict is produced from it.
        let seconds = bound.total.map { Double($0.components.seconds) }
            ?? Self.transportRequiredSeconds
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
                                 timeoutInterval: seconds)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Only where the provider declares one. A header cowork invented is a
        // header a provider may reject, and an empty bearer is a credential
        // claim cowork cannot make.
        if let credential {
            request.setValue("Bearer \(credential)", forHTTPHeaderField: "Authorization")
        }
        return .request(request)
    }

    /// The request that asks a provider what models it offers.
    ///
    /// A GET with no body, and the credential the row declares — nothing else.
    /// The chat builder above is deliberately POST-and-chat-shaped, which is
    /// exactly why this is its own builder rather than a flag on that one.
    ///
    /// Ten seconds, and this one is DELIBERATELY bounded while work is not. A
    /// listing is not work: a model may legitimately think for hours, but a
    /// provider that cannot say what models it offers within ten seconds is
    /// broken, and without a bound of its own the `timeout` fault would name
    /// something nothing could produce.
    static func modelsRequest(to provider: Provider, credential: String?,
                              timeout: TimeInterval = listingSeconds) -> Built {
        guard let path = provider.modelsPath else {
            return .unbuildable("the provider's dialect declares no models path")
        }
        let base = provider.baseURL.hasSuffix("/") ? String(provider.baseURL.dropLast())
            : provider.baseURL
        let leaf = path.hasPrefix("/") ? String(path.dropFirst()) : path
        guard let url = URL(string: "\(base)/\(leaf)") else {
            return .unbuildable("`\(provider.baseURL)` and `\(path)` do not make a URL")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
                                 timeoutInterval: timeout)
        request.httpMethod = "GET"
        if let credential {
            request.setValue("Bearer \(credential)", forHTTPHeaderField: "Authorization")
        }
        return .request(request)
    }

    /// How long one listing may take.
    static let listingSeconds: TimeInterval = 10

    /// What goes on a request that cowork has NOT bounded.
    ///
    /// Not a ceiling and not a policy — a hole in the transport that has to be
    /// filled. `URLRequest.timeoutInterval` is a non-optional `TimeInterval`
    /// and reads anything <= 0 as "use the sixty-second default", so absence
    /// cannot be expressed there and a naive zero would put back the very
    /// ceiling this build removed. A year is far past any generation and far
    /// short of overflow; nothing in cowork reports it, and no verdict is
    /// derived from it.
    static let transportRequiredSeconds: TimeInterval = 365 * 24 * 60 * 60

    /// How long one reachability observation may take.
    ///
    /// A capabilities sweep asks every selected endpoint concurrently, but one
    /// silent host must still have a short ceiling of its own. Kept apart from
    /// `listingSeconds`: catalogue reads a complete answer, while a probe needs
    /// only to establish whether an HTTP status arrived.
    static let probeSeconds: TimeInterval = 3

    /// The request a provider row comes to, or the reason it comes to none.
    ///
    /// Its own answer rather than a thrown error, because neither case is a
    /// fault: one is a request, and the other is configuration this build
    /// cannot act on — which is the caller's to correct.
    enum Built {
        case request(URLRequest)
        case unbuildable(String)
    }
}

// MARK: -

/// The receive: a `URLSession` delegate that counts bytes as they arrive, and
/// the judgement of what they came to.
///
/// A lock rather than actor isolation, for the reason `CaptureRing` gives: the
/// delegate callbacks arrive on the session's own queue, and the only work
/// under this lock is an append and a few integers.
private final class Receive: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let request: URLRequest
    private let ringBytes: Int
    /// What cowork resolved and presented to this provider, to be replaced in
    /// whatever comes back (ADR 006 clause 7). It reaches the body through the
    /// SAME rings a CLI worker's bytes do, so the rule is one mechanism rather
    /// than a second copy written for this transport.
    private let redacting: CredentialRedaction

    private var task: URLSessionTask?
    /// Set by `stop()`, including before the task exists — a cancellation can
    /// land while the session is still being built, and a flag nobody re-read
    /// would leave that receive running.
    private var stopped = false
    /// The status cowork actually saw, or `nil` while nothing has answered.
    private var status: Int?
    /// The bytes, bounded by the ingress limit. Held whole because the decoder
    /// needs the whole body and the retention ring keeps only its tail — which
    /// is precisely what the ingress bound makes safe.
    private var body = Data()
    private var delivered = 0
    /// True once the bound was crossed and cowork cancelled its own receive.
    /// Kept apart from a transport fault, because reporting cowork's own
    /// cancellation as `endpoint.transport=-999` would name the wrong actor.
    private var oversize = false
    /// The NSURLError number a fault carried, which is what the design records
    /// and what a caller searching a log would find. The number and not the
    /// error: a refused connection (-1004), a host that does not resolve
    /// (-1003) and a connection lost mid-body (-1005) are three different
    /// fixes, and nothing else about the error is evidence.
    private var faultCode: Int?
    private var finished = false
    private var waiting: CheckedContinuation<Void, Never>?

    init(request: URLRequest, ringBytes: Int, redacting: CredentialRedaction = .none) {
        self.request = request
        self.ringBytes = max(0, ringBytes)
        self.redacting = redacting
    }

    /// Send the request and receive the answer, WITHOUT judging it.
    ///
    /// Split out so a second consumer can judge the same transport evidence its
    /// own way. `catalogue` reads a models listing, which has no `choices` and
    /// no `finish_reason`; sent through `judged()` a perfectly good listing
    /// comes back `endpoint.dialect=no_choices`, and that refusal path retains
    /// the remote body — which is the one thing a listing must never carry out.
    ///
    /// Everything that makes this receive safe lives BELOW this line and is
    /// therefore shared rather than reimplemented: the incremental 8 MB ingress
    /// bound, the redirect refused where it stands, the paired request and
    /// resource timeouts, and cancellation. A second, simpler HTTP path would
    /// have had none of them.
    func perform() async -> EndpointRelay.Outcome {
        await received()
        return judged()
    }

    /// The same send and receive, stopping where the judging begins.
    func receive() async -> EndpointRelay.Received {
        await received()
        return lock.withLock {
            EndpointRelay.Received(status: status, body: body, oversize: oversize,
                                   faultCode: faultCode)
        }
    }

    private func received() async {
        let configuration = URLSessionConfiguration.ephemeral
        // No stored cookies and no cache. One request, one deadline: the bound
        // is on the request itself, and the resource bound matches it so the
        // loading system never ends a receive on a clock the design did not
        // give it.
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.timeoutIntervalForRequest = request.timeoutInterval
        configuration.timeoutIntervalForResource = request.timeoutInterval
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        // Invalidated on the way out, and it is not tidiness: a session holds
        // its delegate until it is, so a station that relayed all day would
        // hold every receive it had ever finished with.
        defer { session.finishTasksAndInvalidate() }

        // A data task and not an upload task, and it was measured rather than
        // assumed: an upload task adds `Upload-Complete` and
        // `Upload-Draft-Interop-Version` headers of its own, which is cowork
        // putting words in a request the design spells out in full — and it
        // makes no difference to what reaches the wire.
        let started = session.dataTask(with: request)
        let already = lock.withLock { () -> Bool in
            task = started
            return stopped
        }
        // Outside the lock, always: a cancellation runs the completion callback,
        // and calling it with the lock held would deadlock against the very
        // handler that has to record the ending.
        if already { started.cancel() }
        started.resume()

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            guard !finished else {
                lock.unlock()
                continuation.resume()
                return
            }
            waiting = continuation
            lock.unlock()
        }
    }

    /// Stop the receive. Safe before the task exists and safe after it has
    /// finished.
    func stop() {
        lock.lock()
        stopped = true
        let running = finished ? nil : task
        lock.unlock()
        running?.cancel()
    }

    // MARK: The delegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let http = response as? HTTPURLResponse {
            lock.withLock { status = http.statusCode }
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        var crossed: URLSessionTask?
        if !oversize {
            let before = delivered
            delivered += data.count
            if delivered > EndpointRelay.ingressBytes {
                // Everything up to the bound is kept: the bytes are good, and
                // what nobody observed is what came after them. Crossing it
                // CANCELS the receive rather than merely stopping the
                // accounting, because the bound exists to stop the bytes
                // arriving at all.
                oversize = true
                let room = max(0, EndpointRelay.ingressBytes - before)
                if room > 0 { body.append(data.prefix(room)) }
                delivered = EndpointRelay.ingressBytes
                crossed = task
            } else {
                body.append(data)
            }
        }
        lock.unlock()
        crossed?.cancel()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        // Refused where it stands (ADR 009 clause 10). Following it replays the
        // request body — the user's task — to a host the configuration never
        // named, and on 307 and 308 it goes as the same POST carrying the same
        // credential. `nil` leaves the redirect as the response, which is what
        // gets judged.
        lock.withLock { status = response.statusCode }
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didCompleteWithError error: (any Error)?) {
        lock.lock()
        var released: CheckedContinuation<Void, Never>?
        if !finished {
            finished = true
            if let error { faultCode = (error as NSError).code }
            released = waiting
            waiting = nil
        }
        lock.unlock()
        released?.resume()
    }

    // MARK: The acceptance order

    /// What this response came to, judged in one order that stops at the first
    /// thing that disqualifies it.
    ///
    /// Written as an ORDER because "HTTP 200 decides nothing" is not a rule:
    /// left as prose it leaves an implementation free to decode a valid-looking
    /// completion out of an HTTP 500 body and call it success.
    ///
    /// ```
    ///   1  transport fault      → failed. whatever DID arrive is retained, and
    ///                             "no response" is a claim of its own
    ///   2  a redirect           → failed, refused. never followed
    ///   3  status is not 200    → failed. NOT "outside 2xx": a completion-shaped
    ///                             202 means accepted for processing, and the
    ///                             body is NEVER decoded as a completion
    ///   4  not this dialect's   → failed, dialect violation
    ///      completion shape
    ///   5  not exactly one      → failed. zero is nothing to answer with, and
    ///      choice                 two is cowork choosing which answer counts
    ///   6  not a plain          → failed. a tool call is a CONTINUATION this
    ///      assistant message      build cannot take, and it arrives labelled
    ///                             `finish_reason: "stop"`
    ///   7  finish reason        → stop succeeded, anything else failed
    /// ```
    private func judged() -> EndpointRelay.Outcome {
        lock.lock()
        let status = self.status
        let body = self.body
        let faultCode = self.faultCode
        let oversize = self.oversize
        lock.unlock()
        let http = status.map { "endpoint.http=\($0)" }

        // The ingress bound, first, and reported as itself. A build that let
        // this fall through to the transport arm would tell a caller their
        // provider dropped the connection when cowork is the one that stopped
        // it.
        if oversize {
            return unjudged(body,
                            Verdict(state: .failed,
                                    diagnostics: ["endpoint.oversize"] + (http.map { [$0] } ?? []),
                                    strength: .finishReasonOnly))
        }
        if let faultCode {
            // A fault does not establish that no response was observed. Cowork
            // may hold a status line and part of a body, and collapsing the two
            // would make the record say no response existed when it had read
            // one — and throw away the only evidence a caller has about what
            // the provider was in the middle of saying.
            let arrived = http ?? (body.isEmpty ? "endpoint.no_response" : nil)
            return unjudged(body,
                            Verdict(state: .failed,
                                    diagnostics: ["endpoint.transport=\(faultCode)"]
                                        + (arrived.map { [$0] } ?? []),
                                    strength: .finishReasonOnly))
        }
        guard let status else {
            // No fault and no status: nothing answered and nothing said why.
            return unjudged(body,
                            Verdict(state: .failed, diagnostics: ["endpoint.no_response"],
                                    strength: .finishReasonOnly))
        }
        if (300...399).contains(status) {
            return refused("endpoint.redirect=\(status)", body)
        }
        // NOT "outside 2xx", and the difference is the decision: 200 is the
        // only status this dialect declares for a completion, and a 202 says
        // accepted for processing — which this build stores no continuation
        // handle to come back to.
        guard status == 200 else {
            return refused("endpoint.http=\(status)", body)
        }
        switch Self.validated(body) {
        case let .violation(wrong):
            return refused("endpoint.dialect=\(wrong)", body)
        case let .completion(completion):
            return accepted(body, Self.verdict(of: completion), usage: completion.usage)
        }
    }

    /// What steps 4 to 6 made of a body: the one shape that may go on to a
    /// verdict, or the word for what was wrong with it.
    private enum Validation {
        case completion(ValidatedCompletion)
        case violation(String)
    }

    /// The one shape that may reach a verdict: one plain assistant text message
    /// and one finish reason the provider actually emitted, plus whatever
    /// usage the same validated body carried.
    ///
    /// Private for the reason `VerifiedWorkerDeclaration` is unreachable
    /// outside its own validator — raw JSON must not arrive at a verdict
    /// wearing a completion's clothes. Usage rides here so it is read once,
    /// from a body that already passed the dialect gate, and never scavenged
    /// from a refused one.
    private struct ValidatedCompletion {
        let text: String
        let finish: String
        let usage: UsageEvidence
    }

    /// Steps 4 to 6, or the word for what was wrong with the body.
    private static func validated(_ bytes: Data) -> Validation {
        guard let object = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any] else {
            return .violation("body_is_not_json")
        }
        guard let choices = object["choices"] as? [Any] else {
            // A provider's own error object lands here, and so does anything
            // else shaped like neither. The body is retained either way; what
            // cowork will not do is read it as an answer.
            return .violation("no_choices")
        }
        // Zero is nothing to answer with, and two is cowork choosing which
        // answer counts — then reporting the winner as though the provider had
        // chosen it.
        guard choices.count == 1 else {
            return .violation("choices=\(choices.count)")
        }
        guard let choice = choices[0] as? [String: Any] else {
            return .violation("choice_is_not_an_object")
        }
        guard let message = choice["message"] as? [String: Any] else {
            return .violation("choice_carries_no_message")
        }
        guard let role = message["role"] as? String else {
            return .violation("message_has_no_role")
        }
        guard role == "assistant" else {
            return .violation("message_role_is_not_assistant")
        }
        // The SHAPE disqualifies it and not the finish reason, which is the
        // whole of round one's highest-severity finding: a message carrying
        // `tool_calls` can arrive labelled `finish_reason: "stop"`, and it is a
        // continuation this build has neither the authority nor the state to
        // execute (ADR 010). The legacy spelling is the same trap under an
        // older key.
        //
        // Present AND not null: a provider that writes `"tool_calls": null`
        // for a plain answer is saying there are none, and refusing that would
        // be cowork reading JSON's own word for absence as a continuation.
        if present(message["tool_calls"]) {
            return .violation("message_carries_tool_calls")
        }
        if present(message["function_call"]) {
            return .violation("message_carries_a_function_call")
        }
        guard let text = message["content"] as? String else {
            return .violation("message_content_is_not_text")
        }
        guard let finish = choice["finish_reason"] as? String else {
            return .violation("no_finish_reason")
        }
        // An empty reason is not a reason. Filling it in — as `stop`, or as
        // anything — would be inventing the one fact the whole verdict rests
        // on.
        guard !finish.isEmpty else {
            return .violation("finish_reason_is_empty")
        }
        // Usage attaches to every validated completion, including
        // `finish_reason: "length"`. Verdict and usage are independent facts.
        return .completion(ValidatedCompletion(
            text: text, finish: finish,
            usage: UsageEvidence.fromValidatedCompletion(object)))
    }

    /// Whether a JSON member is there at all. `NSNull` is the document saying
    /// the field is absent, and reading it as a value would refuse answers no
    /// provider meant to qualify.
    private static func present(_ member: Any?) -> Bool {
        guard let member else { return false }
        return !(member is NSNull)
    }

    /// Step 7, and it takes a validated completion and nothing looser.
    ///
    /// The weakest honest rule there is, against the same kind of fact the CLI
    /// rule uses: `stop` succeeded, anything else failed. The hedge lives in
    /// the strength rather than in the state, and the reason the provider
    /// actually emitted is quoted verbatim — `content_filter` means write a
    /// different prompt and `length` means ask for less, and a build that
    /// mapped both to one word would leave the two indistinguishable.
    private static func verdict(of completion: ValidatedCompletion) -> Verdict {
        Verdict(state: completion.finish == "stop" ? .succeeded : .failed,
                diagnostics: ["endpoint.finish=\(completion.finish)"],
                strength: .finishReasonOnly)
    }

    // MARK: Which channel the bytes land on

    /// A response cowork accepted as this dialect's completion: the body,
    /// whole, is the transcript, and usage is whatever the validated body
    /// carried.
    private func accepted(_ body: Data, _ verdict: Verdict,
                          usage: UsageEvidence) -> EndpointRelay.Outcome {
        kept(standardOutput: body, standardError: Data(), cut: false, verdict,
             usage: usage)
    }

    /// A response cowork never got to judge — one cut short by a fault or by
    /// the ingress bound. What arrived is the transcript, marked as cut short:
    /// cowork refused nothing here, it simply never saw the end. Usage is
    /// `response_not_judged`: nothing was accepted as a completion, so nothing
    /// may be read as counts.
    private func unjudged(_ body: Data, _ verdict: Verdict) -> EndpointRelay.Outcome {
        kept(standardOutput: body, standardError: Data(), cut: true, verdict,
             usage: UsageEvidence(source: .endpointResponseNotJudged))
    }

    /// A response cowork EXAMINED AND REFUSED.
    ///
    /// **`standardError` is cowork's own note, and beneath it the bytes the
    /// note is about.** A body cowork refused is evidence about a failure
    /// rather than the answer this dispatch produced, so putting it on
    /// `standardOutput` would hand a caller a provider's error object as though
    /// the model had replied with it. It is retained verbatim rather than
    /// summarised away: it is the provider's own account of why this failed,
    /// and the only thing that tells a caller an unloaded model from a bad
    /// request from a quota.
    ///
    /// Usage is never scavenged from a refused body — even when a `usage`
    /// object is sitting in the same JSON. The source word says so.
    private func refused(_ diagnostic: String, _ body: Data) -> EndpointRelay.Outcome {
        var note = Data("cowork refused this response: \(diagnostic)\n".utf8)
        note.append(body)
        return kept(standardOutput: Data(), standardError: note, cut: false,
                    Verdict(state: .failed, diagnostics: [diagnostic],
                            strength: .finishReasonOnly),
                    usage: UsageEvidence(source: .endpointResponseNotJudged))
    }

    /// Both channels, frozen through the same rings a CLI worker's are, so what
    /// is kept is truncated and SAID to be truncated by machinery that already
    /// exists.
    ///
    /// `cut` decides the one word a reader acts on differently: an HTTP body
    /// that ran to its end is an `eof` — the channel ended and nothing follows
    /// — and a body stopped by a fault or by the ingress bound is a
    /// `forcedCutoff`, because the bytes are good and what nobody observed is
    /// what came after them.
    private func kept(standardOutput: Data, standardError: Data, cut: Bool,
                      _ verdict: Verdict, usage: UsageEvidence) -> EndpointRelay.Outcome {
        let ending: CaptureEnding = cut ? .forcedCutoff : .eof
        // Both channels redact, and `standardError` is the one that matters
        // most here: a REFUSED body is retained verbatim by design, because it
        // is the only thing that tells a quota from a bad request — and a
        // provider's refusal is exactly where the presented token gets quoted
        // back (ADR 006 clause 9).
        let output = CaptureRing(capacity: ringBytes, redacting: redacting)
        output.append(standardOutput)
        output.finish(ending)
        let errors = CaptureRing(capacity: ringBytes, redacting: redacting)
        errors.append(standardError)
        errors.finish(ending)
        let captured = CapturedOutput(standardOutput: output.freezeAndSnapshot(),
                                      standardError: errors.freezeAndSnapshot())
        return EndpointRelay.Outcome(
            verdict: verdict,
            output: RetainedOutput(standardOutput: captured.standardOutput.summarised,
                                   standardError: captured.standardError.summarised),
            captured: captured,
            sawEOF: cut ? .no : .yes,
            usage: usage)
    }
}
