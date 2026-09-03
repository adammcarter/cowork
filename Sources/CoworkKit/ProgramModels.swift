import Darwin
import Foundation

/// What a configured PROGRAM says it offers, asked by running it.
///
/// `EndpointRelay`'s opposite number. That one opens a socket and reads a body;
/// this one starts a process and reads what it says — and the two answer the
/// same question for `catalogue`, which is why the fault vocabulary is shared
/// rather than doubled. A caller branching on `listing-fault` must not have to
/// learn two closed sets for one tool.
///
/// **Nothing here names a product.** The row selects a reviewed format and this
/// file owns the format; which program speaks which is a fact about somebody's
/// configuration and never about this build.
///
/// ## What the program gets
///
/// The row's own executable, the arguments the models table declared, and
/// nothing else. No task, no workspace, no standing prose, no continuation
/// handle, no model, no effort — a listing has no use for any of them, and a
/// substitution nobody needs is a substitution somebody can aim. The child
/// working directory is COWORK'S OWN (`workspace: nil`), so a listing cannot be
/// steered by a directory a caller chose. The environment is
/// `ChildEnvironment.built` over the row's declared entries plus whatever
/// credential the caller resolved: the reviewed PATH, `HOME`, `USER`, `LANG`,
/// and nothing inherited by accident.
///
/// ## What it costs, at most
///
/// One process, `ModelsBound.wait` of wall time, and `ModelsBound.outputBytes`
/// of output. Crossing either ends the program — the whole GROUP, so a helper
/// it started goes with it (ADR 022 clause 4) — and is reported as cowork's own
/// stop rather than as something the program did. Every exit path here reaps.
public enum ProgramModels {

    /// What asking one program came to.
    public enum Answer: Equatable, Sendable {
        /// The source structurally identified models: exact identifiers, and
        /// whatever it said about how each may be run. `defaultModel` is the
        /// one a bare dispatch reaches, where the source says at all.
        case catalogue([ListedModel], defaultModel: String?)
        /// The program answered and COWORK DID NOT PARSE IT. These are its own
        /// lines, in the order it printed them, and they are model identifiers
        /// only if the program happened to print them that way.
        ///
        /// The honest answer for a printed listing, and the reason is the one
        /// `Catalogue.renderable` gives about an identifier: a caller pastes
        /// what they read straight back into `dispatch`, so a WRONG identifier
        /// is worse than none at all. Guessing which token of
        /// `  * something-4.6 (default)` is the name means writing a grammar
        /// per program in the one file that must not know about any of them,
        /// and getting it wrong once means an agent dispatching at a model that
        /// does not exist while cowork says it does.
        case transcript([String])
        /// Why there is no listing, in cowork's own closed words.
        case fault(Catalogue.Fault, detail: String?)
    }

    // MARK: Asking

    /// Run the program and answer.
    ///
    /// - Parameters:
    ///   - selection: the reviewed source and the arguments that make the
    ///     program speak it.
    ///   - executable: the ROW'S own frozen pathname. Never anything the models
    ///     table named, because it may not name one.
    ///   - identity: what the snapshot admitted at that pathname, so the spawn
    ///     seam re-verifies it exactly as a dispatch does (ADR 007 clause 10).
    ///   - declared: the row's environment entries, plus a resolved credential
    ///     under the row's declared key, if any. Never logged, never rendered.
    ///   - redacting: the values COWORK ITSELF RESOLVED for this row (ADR 006
    ///     clause 7). A program's stdout is untrusted input and a program is
    ///     free to print what it was given, so the one thing standing between a
    ///     resolved secret and a rendered answer is this replacement. `.none`
    ///     for a row that declared no credential, which costs nothing.
    ///   - bytes: the read bound. A parameter so a test can prove the bound is
    ///     the thing that stops a program rather than the test's patience.
    ///   - wait: the wall bound, a parameter for the same reason.
    public static func asked(
        _ selection: ModelsSelection,
        running executable: String,
        identity: FileIdentity? = nil,
        declaring declared: [String: String] = [:],
        redacting redaction: CredentialRedaction = .none,
        control: any ProcessControl = RealProcessControl(),
        bytes: Int = ModelsBound.outputBytes,
        within wait: Duration = ModelsBound.wait
    ) async -> Answer {
        let stdio = (input: Pipe(), output: Pipe(), errors: Pipe())
        let pid: pid_t
        do {
            pid = try control.spawn(
                Invocation(executable: executable, executableIdentity: identity,
                           arguments: selection.arguments),
                in: nil,
                environment: ChildEnvironment.built(declaring: declared),
                stdio: stdio)
        } catch {
            // NOT `command_failed`: nothing ran. The two have different fixes —
            // a program that is not installed against one that answered badly —
            // and the detail is COWORK'S OWN description of the stop, never a
            // byte the program wrote, because no program wrote any.
            try? stdio.input.fileHandleForReading.close()
            try? stdio.input.fileHandleForWriting.close()
            try? stdio.output.fileHandleForReading.close()
            try? stdio.output.fileHandleForWriting.close()
            try? stdio.errors.fileHandleForReading.close()
            try? stdio.errors.fileHandleForWriting.close()
            return .fault(.notStarted, detail: Self.stop(of: error))
        }

        // The child owns its three ends from the spawn; a parent still holding
        // one is a pipe that never reaches EOF.
        try? stdio.input.fileHandleForReading.close()
        try? stdio.output.fileHandleForWriting.close()
        try? stdio.errors.fileHandleForWriting.close()

        let said = BoundedChannel(bound: bytes)
        // Drained and DISCARDED. A program's diagnostics are not its listing,
        // and a reader that ignored this channel entirely would wedge any
        // program that fills it — the pipe is finite, and a blocked write is a
        // program that never answers.
        let heard = BoundedChannel(bound: bytes)
        let output = stdio.output.fileHandleForReading
        let errors = stdio.errors.fileHandleForReading
        BoundedChannel.draining(output, into: said)
        BoundedChannel.draining(errors, into: heard)

        let program = Program(pid: pid, control: control, said: said, stdio: stdio,
                              deadline: ContinuousClock().now.advanced(by: wait))

        switch selection.source.wire {
        case .commandOutput: return await printed(from: program, redacting: redaction)
        case .stdioJSONRPCModelList: return await conversed(with: program, redacting: redaction)
        }
    }

    // MARK: The program, while it runs

    /// One running program and the two questions anything here asks of it: has
    /// it ended, and is cowork out of time. A type rather than six locals,
    /// because ENDING IT IS AN ORDERING — the group is signalled while the
    /// leader is still un-reaped, or the number being signalled is one somebody
    /// else may already hold — and an ordering spread across two wire readers
    /// is an ordering that will differ between them.
    private final class Program {
        let pid: pid_t
        let control: any ProcessControl
        let said: BoundedChannel
        /// **The three pipes themselves, held for the whole conversation.**
        ///
        /// Not tidiness. `Pipe` owns its descriptors and closes them when it is
        /// released, and holding one of its `FileHandle`s does not hold the
        /// `Pipe` — so a local tuple whose last USE is the spawn can be
        /// released while the reader threads are still on the other end of it.
        /// Measured 2026-09-03 and it is exactly as nasty as that sounds: the
        /// conversational source read nothing for its whole bound and reported
        /// a timeout, while the same code with one extra statement in it worked
        /// every time. A test that passes because of where ARC happened to put
        /// a release is a test that will fail on somebody else's machine.
        let stdio: (input: Pipe, output: Pipe, errors: Pipe)
        let deadline: ContinuousClock.Instant
        private let clock = ContinuousClock()
        private var reaped = false
        private var inputClosed = false

        var input: FileHandle { stdio.input.fileHandleForWriting }

        init(pid: pid_t, control: any ProcessControl, said: BoundedChannel,
             stdio: (input: Pipe, output: Pipe, errors: Pipe),
             deadline: ContinuousClock.Instant) {
            self.pid = pid
            self.control = control
            self.said = said
            self.stdio = stdio
            self.deadline = deadline
            // A program that dies while cowork is mid-write must not take
            // cowork with it. The same `F_SETNOSIGPIPE` the guardian's own
            // writer sets, and for the same reason: SIGPIPE's default action
            // terminates, and the server is holding other people's workers.
            _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
        }

        var outOfTime: Bool { clock.now >= deadline }

        /// Whether the child has reported an ending, WITHOUT reaping it — the
        /// zombie keeps the group id reserved, which is the whole pid-reuse
        /// defence. A seam that cannot answer is not an answer: the safe
        /// reading is that the program is still running, so nothing is reported
        /// as an ending nobody observed.
        var hasEnded: Bool {
            ((try? control.statusWithoutReaping(pid, blocking: false)) ?? nil) != nil
        }

        func send(_ line: Data) {
            var framed = line
            framed.append(0x0A)
            let descriptor = input.fileDescriptor
            framed.withUnsafeBytes { bytes in
                var sent = 0
                while sent < bytes.count {
                    let wrote = Darwin.write(descriptor, bytes.baseAddress! + sent, bytes.count - sent)
                    if wrote <= 0 { break }
                    sent += wrote
                }
            }
        }

        func closeInput() {
            guard !inputClosed else { return }
            inputClosed = true
            try? input.close()
        }

        func pause() async {
            try? await Task.sleep(for: ModelsBound.pollInterval)
        }

        /// Wait for the channel to finish, bounded, then take the ending.
        ///
        /// Everything the program wrote is already in the pipe once it has
        /// ended; whether that pipe can still END is a question about the
        /// GROUP, and a child the program backgrounded inherited the write end.
        /// So the grace is a backstop and never the pacing.
        func settle() async -> ExitStatus {
            let status = end()
            // Bounded, because EOF is not cowork's to promise: a child the
            // program backgrounded inherited the write end, and a pipe
            // something still holds never ends (ADR 022 clause 4). The kill
            // `end()` performs closes every write end the GROUP holds, so on
            // every ordinary path this waits microseconds and takes the last
            // chunk that arrived between the exit and the EOF.
            let closing = clock.now.advanced(by: ModelsBound.closingGrace)
            while !said.ended, clock.now < closing {
                await pause()
            }
            return status
        }

        /// Kill the whole group and take the ending. Idempotent, and the only
        /// way this file ever finishes with a program — so no path leaves a
        /// process behind, including the ones that fault.
        @discardableResult
        func end() -> ExitStatus {
            closeInput()
            guard !reaped else { return .unreported }
            // Asked BEFORE the reap, and that ordering is the whole safety of
            // it: until the ending is taken the zombie still reserves the group
            // id. After the reap the number is free, and a signal is aimed at
            // whoever was given it next.
            if !control.groupIsGone(pid) {
                _ = control.signalGroup(pid, SIGKILL)
            }
            reaped = true
            guard let status = try? control.reap(pid) else { return .unreported }
            return ExitStatus(waitStatus: status)
        }
    }

    /// Cowork's own word for how a spawn stopped. Structural: it names what
    /// cowork could not do, and never quotes anything a program produced —
    /// because on this path no program ever ran.
    private static func stop(of error: any Error) -> String {
        switch error as? SpawnFailure {
        case let .couldNotStart(_, errno): errno == ENOENT ? "absent" : "could_not_start"
        case .couldNotContain: "could_not_contain"
        case .invalidProcessImagePath: "not_an_absolute_image"
        case .executableChangedSinceAdmission: "changed_since_admission"
        case .executableNoLongerAdmissible: "no_longer_admissible"
        case nil: "could_not_start"
        }
    }

    /// How an ending is said, in cowork's own words. `exit:0` and `signal:9`
    /// are two facts and stay two words — cowork's own SIGKILL lands in the
    /// second, so nothing may read blame off a number alone.
    private static func ending(_ status: ExitStatus) -> String {
        switch status {
        case let .exited(code): "exit:\(code)"
        case let .killed(signal): "signal:\(signal)"
        case .unreported: "unreported"
        }
    }

    // MARK: `command_output` — the program prints, cowork reproduces

    private static func printed(from program: Program,
                                redacting redaction: CredentialRedaction) async -> Answer {
        // Closed at once. A program handed a stdin that never ends is a program
        // that may wait on it forever, and this source has nothing to say.
        program.closeInput()

        while true {
            // OVERSIZE FIRST, and the order is the decision. A program past the
            // bound is stopped by cowork, and reading its exit status first
            // would report cowork's own limit as something the program did —
            // the same misattribution the endpoint path already pins.
            if program.said.overflowedTheBound {
                program.end()
                return .fault(.responseTooLarge, detail: nil)
            }
            if program.hasEnded { break }
            if program.outOfTime {
                program.end()
                return .fault(.timeout, detail: nil)
            }
            await program.pause()
        }

        let status = await program.settle()
        // Checked again after the drain: the last chunk arrives between the
        // exit and the EOF, and a program that printed a gigabyte and exited
        // cleanly is still a program whose answer cowork does not hold.
        if program.said.overflowedTheBound {
            return .fault(.responseTooLarge, detail: nil)
        }
        // A program that says its own run failed has not given cowork a
        // listing, whatever it printed on the way. Rendering that output as an
        // answer would be cowork overruling the program about its own success.
        guard status == .exited(code: 0) else {
            return .fault(.commandFailed, detail: ending(status))
        }
        // REDACTED BEFORE ANYTHING READS IT. A program prints what it likes,
        // including the credential cowork just handed it, and a transcript is
        // exactly the "retained transcript entry" ADR 006 clause 7 names. Done
        // over the raw bytes rather than the decoded lines so a value split
        // across what would become two lines is still one occurrence.
        guard let text = String(data: redaction.applied(to: program.said.captured),
                                encoding: .utf8) else {
            // Strictly: `String(decoding:as:)` would substitute U+FFFD and hand
            // back a transcript that is not what the program printed. A
            // transcript that has been edited is not a transcript.
            return .fault(.malformedBody, detail: "not_utf8")
        }
        return .transcript(lines(of: text))
    }

    /// The program's output as lines.
    ///
    /// A trailing newline TERMINATES the last line rather than starting an
    /// empty one — `"a\nb\n"` and `"a\nb"` are both two lines, and no output at
    /// all is none. Interior blank lines are kept: they are what the program
    /// printed, and a transcript that tidied them would be a transcript cowork
    /// had edited.
    static func lines(of text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var parts = text.components(separatedBy: "\n")
        if parts.last == "" { parts.removeLast() }
        return parts
    }

    // MARK: `stdio_jsonrpc_model_list` — cowork asks, in order

    /// The handshake, and it is a REAL one rather than two frames posted at
    /// once.
    ///
    /// `initialize` is answered before `model/list` is sent, which is what
    /// makes the order load-bearing in this code and not merely in the byte
    /// stream. A program that never completes the handshake therefore never
    /// sees the question — and cowork reports that it did not answer rather
    /// than reporting a listing it never asked for.
    private static func conversed(with program: Program,
                                  redacting redaction: CredentialRedaction) async -> Answer {
        program.send(frame(id: Self.handshakeID, method: "initialize",
                           params: Handshake()))
        switch await awaiting(Self.handshakeID, from: program, redacting: redaction) {
        case let .fault(fault, detail): return .fault(fault, detail: detail)
        case let .reply(object):
            guard object["error"] == nil else {
                program.end()
                return .fault(.noAnswer, detail: "handshake_refused")
            }
        }

        program.send(frame(id: Self.listingID, method: "model/list", params: NoParameters()))
        let reply: [String: Any]
        switch await awaiting(Self.listingID, from: program, redacting: redaction) {
        case let .fault(fault, detail): return .fault(fault, detail: detail)
        case let .reply(object): reply = object
        }
        // Told to go the way a turn-taking program is told: its input is
        // closed. `end()` still runs underneath, so nothing survives this call
        // either way.
        program.closeInput()
        _ = await program.settle()
        return read(reply)
    }

    /// The two request ids, fixed rather than minted. One conversation, two
    /// questions, and a reply is matched by the id it carries — which is what
    /// makes an interleaved notification something to skip rather than
    /// something to mistake for an answer.
    private static let handshakeID = 0
    private static let listingID = 1

    private enum Waited {
        case reply([String: Any])
        case fault(Catalogue.Fault, String?)
    }

    /// Wait for the reply carrying this id, or say why one never came.
    private static func awaiting(_ id: Int, from program: Program,
                                 redacting redaction: CredentialRedaction) async -> Waited {
        var programEnded: ContinuousClock.Instant?
        let clock = ContinuousClock()
        while true {
            if program.said.overflowedTheBound {
                program.end()
                return .fault(.responseTooLarge, nil)
            }
            if let found = replyLine(withID: id, in: program.said.captured) {
                // The reply is redacted before it is READ, not before it is
                // rendered: a credential reflected back inside a model id would
                // otherwise become an identifier cowork vouches for.
                let line = redaction.applied(to: found)
                // Duplicate keys first, and before the object exists.
                // Foundation keeps the LAST of a repeated key, so
                // `{"nextCursor":"x","nextCursor":null}` would read as complete
                // while the reply itself says it is not — the same scan the
                // endpoint path runs, for the same reason.
                guard !ModelsBody.duplicated(in: line) else {
                    program.end()
                    return .fault(.malformedBody, "duplicate_key")
                }
                guard let object = try? JSONSerialization.jsonObject(with: line)
                    as? [String: Any]
                else {
                    program.end()
                    return .fault(.malformedBody, "reply")
                }
                return .reply(object)
            }
            // The channel finished and the answer was not in it. The pipe
            // closing mid-reply lands here, and it is NOT a timeout: cowork
            // knows exactly what happened and waiting out the bound would
            // report a stop it had already observed as one it had not.
            if program.said.ended {
                let status = program.end()
                return .fault(.noAnswer, "closed:\(ending(status))")
            }
            if let since = programEnded {
                // The last bytes arrive between the exit and the EOF, so the
                // program having ended is not yet an answer about what it said.
                if clock.now >= since.advanced(by: ModelsBound.closingGrace) {
                    let status = program.end()
                    return .fault(.noAnswer, "ended:\(ending(status))")
                }
            } else if program.hasEnded {
                programEnded = clock.now
            }
            if program.outOfTime {
                program.end()
                return .fault(.timeout, nil)
            }
            await program.pause()
        }
    }

    /// Who cowork says it is. A name and nothing else: a handshake is not a
    /// place to describe a machine.
    private struct Handshake: Encodable {
        struct Client: Encodable {
            let name = "cowork"
            let title = "cowork"
            let version = "1"
        }
        let clientInfo = Client()
    }

    /// A question that takes none. `{}` on the wire, and not an absent member —
    /// a request whose `params` is missing is a different request.
    private struct NoParameters: Encodable {}

    private struct Request<Parameters: Encodable>: Encodable {
        let jsonrpc = "2.0"
        let id: Int
        let method: String
        let params: Parameters
    }

    /// One request as line-delimited JSON.
    ///
    /// **`JSONEncoder` with `withoutEscapingSlashes`, never
    /// `JSONSerialization`.** That one writes `model\/list`, which is legal
    /// JSON and decodes back to the same string — and is a different sequence
    /// of BYTES, which is what a program comparing text sees. Measured
    /// 2026-09-03: it is what a fixture checking for the method it was sent
    /// actually receives, and the whole conversation stopped there. Cowork has
    /// no way to know whether the program on the other end parses or matches,
    /// so it sends the plainest bytes that say what it means. `sortedKeys`
    /// for the same reason: two runs that differ only in member order are two
    /// requests as far as anything reading the text is concerned.
    private static func frame(id: Int, method: String, params: some Encodable) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        // Cowork's own values, every one of them a literal — a failure here
        // would mean Foundation itself is broken rather than anything about a
        // program or a caller.
        return (try? encoder.encode(Request(id: id, method: method, params: params))) ?? Data()
    }

    /// The COMPLETE reply carrying this id, if the bytes so far hold one.
    ///
    /// Only whole lines are read: a half-arrived line is not a message, and
    /// parsing one would make the answer depend on how the kernel happened to
    /// chunk the pipe. Anything whose id is not this one is skipped, which is
    /// what a program's own notifications are — measured 2026-09-03, a real
    /// one arrived between the handshake reply and the listing.
    ///
    /// The `jsonrpc` member is NOT required. Measured on the same run: real
    /// replies carry `id` and `result` and no version field, and demanding one
    /// would refuse every answer this source exists to read.
    private static func replyLine(withID id: Int, in data: Data) -> Data? {
        guard let complete = data.lastIndex(of: 0x0A) else { return nil }
        for line in data[..<complete].split(separator: 0x0A) {
            let bytes = Data(line)
            guard !bytes.isEmpty,
                  let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                  let carried = object["id"] as? Int, carried == id
            else { continue }
            return bytes
        }
        return nil
    }

    /// The listing inside a reply, read STRICTLY.
    ///
    /// Strictly, because "a reply arrived" is not the same claim as "this is
    /// the catalogue". A member with no usable identifier fails the WHOLE
    /// listing rather than being skipped — the rule `ModelsBody` already keeps
    /// for an endpoint, and for its reason: a list with a hole in it, rendered
    /// as a catalogue, is a caller told a model does not exist when the program
    /// says it does.
    private static func read(_ reply: [String: Any]) -> Answer {
        if reply["error"] != nil { return .fault(.noAnswer, detail: "error") }
        guard let result = reply["result"] as? [String: Any] else {
            return .fault(.malformedBody, detail: "no_result")
        }
        // A cursor means the program says there is more. This build does not
        // follow one and will not call a first page the catalogue — the same
        // refusal `has_more` gets on the endpoint path.
        switch result["nextCursor"] {
        case .none, is NSNull: break
        case is String: return .fault(.incompleteListing, detail: nil)
        default: return .fault(.malformedBody, detail: "cursor")
        }
        guard let members = result["data"] as? [Any] else {
            return .fault(.malformedBody, detail: "no_data")
        }
        var models: [ListedModel] = []
        var fallback: String?
        for member in members {
            guard let member = member as? [String: Any],
                  let id = member["id"] as? String, !id.isEmpty
            else { return .fault(.malformedBody, detail: "model") }

            var efforts: [String] = []
            switch member["supportedReasoningEfforts"] {
            case .none, is NSNull: break
            case let declared as [Any]:
                for entry in declared {
                    guard let entry = entry as? [String: Any],
                          let effort = entry["reasoningEffort"] as? String, !effort.isEmpty
                    else { return .fault(.malformedBody, detail: "effort") }
                    efforts.append(effort)
                }
            default: return .fault(.malformedBody, detail: "efforts")
            }

            let defaultEffort: String?
            switch member["defaultReasoningEffort"] {
            case .none, is NSNull: defaultEffort = nil
            case let declared as String: defaultEffort = declared.isEmpty ? nil : declared
            default: return .fault(.malformedBody, detail: "default_effort")
            }

            // FIRST wins, in the order the program listed them. A reply naming
            // two defaults is contradictory, and refusing the whole listing
            // over it would take away identifiers that are perfectly good — the
            // contradiction puts no hole in the list.
            if fallback == nil, member["isDefault"] as? Bool == true { fallback = id }
            models.append(ListedModel(id: id, efforts: efforts, defaultEffort: defaultEffort))
        }
        return .catalogue(models, defaultModel: fallback)
    }
}
