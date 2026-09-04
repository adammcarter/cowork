import CoworkKit
import Foundation
import MCP

/// THE SERVER A CHILD WORKER TALKS TO, and it is not the one its parent uses.
///
/// **Who starts it is the whole security story.** This is not spawned by
/// cowork; it is spawned by the WORKER, as one of the worker's own MCP servers,
/// exactly as that worker's row already spawns four others. So it inherits the
/// worker's environment — which cowork itself wrote — and that environment
/// carries the PATHS it may write to and the secret it writes under. There is
/// no dispatch identifier here and never was: identity IS the path, and no tool
/// argument can name a dispatch, so nothing a worker passes on the wire changes
/// where a word of this lands.
///
/// **But the path and the token come from the same place**, and until
/// 2026-09-04 that sentence was written as though it were a containment. It is
/// not. This process speaks for whatever its environment names — a process
/// launched with another dispatch's `COWORK_MESSAGE_PATH` writes into that
/// dispatch's journal, and a journal path is `<root>/<id>/worker`, which is
/// guessable. What decides whether those words are BELIEVED is the seal: every
/// message and question is stamped with this environment's token, and the
/// parent reads them back against the token its own record names. A stranger's
/// words land in the file and are not this dispatch's (`WorkerJournal`), which
/// is a containment on the reading rather than on the writing — and, per ADR
/// 002, is worth exactly what a bearer token among same-user processes is
/// worth.
///
/// **Nothing here can reach another dispatch's RECORD.** There is no records
/// store, no configuration and no socket. The whole surface writes to the files
/// named in one environment, which is why a child holding these tools cannot
/// cancel a sibling, cannot start work, and cannot read anybody's transcript.
///
/// A worker started with no channel in its environment gets a server that
/// serves the tools and refuses each call BY NAME, rather than no server at
/// all. A model that cannot see the tools cannot be told why they are missing.
func serveOneChildWorker() async -> Never {
    let environment = ProcessInfo.processInfo.environment

    /// WHICH DISPATCH THIS IS, read from the environment cowork wrote and from
    /// nowhere else. `nil` when the row did not opt in, which is a refusal with
    /// a reason rather than a crash.
    let channel: DeclarationChannel? = {
        guard let declare = environment["COWORK_DECLARE_PATH"],
              let token = environment["COWORK_DECLARE_TOKEN"] else { return nil }
        // THE JOURNAL IS READ FROM ITS OWN PATH AND NEVER DERIVED FROM THE
        // DECLARATION'S. They are two directories: the declaration is evidence
        // for one run and is removed with it, and the journal outlives the run
        // because the parent reads it after the ending. A child that assumed
        // they were the same directory would write every message and every
        // question into the one that is about to be deleted, and its parent
        // would find an empty journal and believe it had said nothing.
        //
        // Absent means an older cowork that had only one directory, and the
        // channel's own default — the declaration's — is exactly right for it.
        let journal = environment["COWORK_MESSAGE_PATH"].map {
            WorkerJournal(directory: URL(fileURLWithPath: $0).deletingLastPathComponent())
        }
        return DeclarationChannel(
            directory: URL(fileURLWithPath: declare).deletingLastPathComponent(), token: token,
            journal: journal)
    }()

    let server = Server(name: "cowork-worker", version: coworkReleaseVersion,
                        capabilities: .init(tools: .init()))

    /// WHAT THIS SERVER HAS ASKED AND NOT YET HANDED AN ANSWER BACK FOR.
    ///
    /// It exists because a blocked tool call is abandoned by harnesses long
    /// before a person answers, and the SERVER survives it. Measured 2026-09-04:
    /// opencode kills a silent call at 60s, codex at 300s with no cancellation
    /// signal at all, and claude's idle watchdog fires at 30 minutes of silence.
    /// In every one of those the agent's natural next move is to call
    /// `ask_parent` again with the same words.
    ///
    /// Without this, that mints a SECOND question and puts the same words in
    /// front of the same person twice — and the answer they already gave sits in
    /// a journal nothing is reading. With it, a re-ask rejoins the question that
    /// is already open and returns an answer that has landed in the meantime at
    /// once.
    ///
    /// The entry is dropped once an answer has actually been handed back, which
    /// is what keeps a genuine second ask of the same words — "has the deploy
    /// finished?", asked again ten minutes later — a new question rather than a
    /// stale answer.
    let openQuestions = OpenQuestions()

    /// EVERY CALL READ AND NOT YET ANSWERED — see `CallsInFlight` for the eight
    /// runs that put it here. It is what stops this process leaving in the
    /// middle of the tool a worker calls last.
    let inFlight = CallsInFlight()

    await server.withMethodHandler(ListTools.self) { _ in
        ListTools.Result(tools: ChildTool.all)
    }

    await server.withMethodHandler(CallTool.self) { request in
        guard let channel else {
            return refusal("""
                worker.no_channel: this process was not started by cowork as a dispatch's \
                worker, so there is no parent to speak to. Cowork gives a worker the channel \
                in its environment; nothing here can invent one.
                """)
        }
        guard let tool = ChildTool(rawValue: request.name) else {
            return refusal("worker.unknown_tool: \(request.name) is not one of "
                + ChildTool.allCases.map(\.rawValue).joined(separator: ", "))
        }
        switch tool {
        case .tell:
            return told(request.arguments ?? [:], through: channel)
        case .ask:
            return await asked(request.arguments ?? [:], through: channel,
                               reporting: request._meta?.progressToken, to: server,
                               remembering: openQuestions, until: inFlight)
        case .finish:
            return reported(request.arguments ?? [:], through: channel)
        }
    }

    do {
        try await server.start(transport: AnsweringStdioTransport(inner: StdioTransport(),
                                                                  calls: inFlight))
    } catch {
        FileHandle.standardError.write(Data("cowork: \(error)\n".utf8))
        exit(74)   // EX_IOERR
    }
    // THE READER IS DONE, WHICH IS NOT THE SAME AS THIS SERVER BEING DONE.
    // `waitUntilCompleted` awaits the receive loop alone; the SDK dispatches
    // each request into a task nothing joins, so exiting here abandoned every
    // handler still running — measured as `finish` writing nothing and saying
    // nothing 7 times in 8, and writing without saying once.
    await server.waitUntilCompleted()
    // So the calls already admitted are answered first. `ask_parent` gives up
    // here rather than waiting on a person nobody will hear from, and the other
    // two are synchronous writes that were already all but done.
    await inFlight.drain()
    exit(0)
}

/// One message, appended or refused, with the refusal in the worker's own terms.
private func told(_ arguments: [String: Value],
                  through channel: DeclarationChannel) -> CallTool.Result {
    guard case let .string(level)? = arguments["level"],
          let read = WorkerMessage.Level(rawValue: level) else {
        return refusal("tell_parent.level: one of "
            + WorkerMessage.Level.allCases.map(\.rawValue).joined(separator: ", "))
    }
    guard case let .string(message)? = arguments["message"], !message.isEmpty else {
        return refusal("tell_parent.message: what you have to say, as a non-empty string")
    }
    do {
        try channel.send(WorkerMessage(level: read, text: message), token: channel.token)
    } catch {
        return refusal("\(error)")
    }
    // The count back, so a worker can see it is approaching the bound rather
    // than discovering it by being refused.
    return CallTool.Result(content: [.text("sent: \(channel.messages().count) of "
        + "\(DeclarationChannel.maximumMessages) this dispatch may send")])
}

/// One question, asked and then WAITED ON.
///
/// **This call does not return until somebody answers**, and that is the whole
/// of what makes it different from `tell_parent`. The worker's process stays
/// where it is, holding everything it has worked out so far, and carries on with
/// the answer in hand — which is the point: a worker that gave up and started
/// again would have to be told everything it already knew.
///
/// **There is no timeout here and none is wanted**, and what actually bounds
/// the wait depends on the row — which this said wrongly until 2026-09-04.
///
/// ```
///   a [session] row     input_wait_seconds, per row, opt in, no default
///   a one-shot row      timeout_seconds — the dispatch ceiling, and nothing else
///   a row with neither  nothing. it waits, which is what the product already
///                       means by "a row that declared no ceiling runs unbounded"
/// ```
///
/// `input_wait_seconds` is read only inside a `[cli.<name>.session]` table with
/// a driver (`Configuration`), so the dispatcher hands the question watcher
/// `.unbounded` for every one-shot row — and a one-shot row is exactly the case
/// this tool exists for, because a one-shot worker is the one most likely to hit
/// a fork nobody anticipated. Both bounds are enforced on the PARENT'S side
/// where the row's rules are known. A second one invented here would be a limit
/// the row never declared, ending a worker mid-thought because a human was at
/// lunch.
///
/// **But the HARNESS has one, and blocking silently loses to it.** Measured
/// 2026-09-04 across three harnesses: opencode abandons a silent tool call at
/// 60s, codex at 300s of hard wall clock, and claude has a 30-minute idle timer
/// on silence. A progress notification resets the first and the third — opencode
/// passes `resetTimeoutOnProgress: true` with no total ceiling, so a heartbeating
/// call there waits unboundedly — and codex is immune to it, because its bound is
/// wall clock and not idleness. So this heartbeats every fifteen seconds, which
/// costs one notification a minute per waiting worker and buys unbounded waiting
/// on two of the three. Codex needs its own configuration key, which is the
/// dispatcher's business and not this file's.
///
/// **And the answer survives the call being abandoned**, which is the half that
/// matters on codex, where nothing tells this process the caller has gone. The
/// question and the answer both live in the journal, and `OpenQuestions` makes a
/// re-ask rejoin the question already open instead of asking the person twice.
///
/// **It polls rather than watching the file.** A kqueue on the answer file would
/// be a descriptor and a run loop in a process whose whole job is to serve three
/// tools over stdio, and the event it would deliver early is one a person is
/// about to take minutes to produce. A quarter of a second of latency against a
/// human decision is not a cost anybody can measure.
private func asked(_ arguments: [String: Value],
                   through channel: DeclarationChannel,
                   reporting token: ProgressToken?,
                   to server: Server,
                   remembering open: OpenQuestions,
                   until inFlight: CallsInFlight) async -> CallTool.Result {
    guard case let .string(question)? = arguments["question"], !question.isEmpty else {
        return refusal("ask_parent.question: what you need to know, as a non-empty string")
    }
    let number: Int
    switch await open.number(for: question, on: channel) {
    case let .success(minted): number = minted
    case let .failure(refused): return refusal("\(refused)")
    }

    /// How often a waiting call says it is still there.
    ///
    /// Fifteen seconds against a measured sixty, so a harness that resets on
    /// progress sees three heartbeats inside the window it would otherwise
    /// abandon the call in. Cheaper than that buys nothing; slower than twenty
    /// loses opencode.
    let heartbeat = Duration.seconds(15)
    var lastBeat = ContinuousClock.now
    var beats = 0.0

    while !Task.isCancelled {
        // THE CLIENT HAS HUNG UP. Checked beside cancellation and treated the
        // same way, because it means the same thing: there is nobody left to
        // hand an answer to. Waiting on regardless would hold this process open
        // for a person who can no longer reach it, and the drain that lets
        // `finish` and `tell_parent` answer would never complete.
        if await inFlight.shouldGiveUp { break }
        if let answer = channel.journal.answer(to: number) {
            // Dropped only now, and only because the answer is genuinely on its
            // way back to the worker. Dropping it when the call was abandoned
            // would put the same question in front of the person again.
            await open.delivered(question)
            return CallTool.Result(content: [.text(answer.text)])
        }
        if let token, lastBeat.duration(to: .now) >= heartbeat {
            lastBeat = .now
            beats += 1
            // NO TOTAL, deliberately. `progress / total` would be cowork
            // claiming to know how far through a person's decision this is,
            // which is not a thing anybody can know — the count says only that
            // this call is still alive and still waiting.
            try? await server.notify(ProgressNotification.message(.init(
                progressToken: token, progress: beats, total: nil,
                message: "waiting on question \(number): the parent has not answered yet")))
        }
        try? await Task.sleep(for: .milliseconds(250))
    }
    // The caller cancelled, or hung up. The question STAYS open either way, so
    // if the same worker asks again it rejoins this one rather than asking the
    // person twice, and an answer written in the meantime comes back at once.
    return refusal("""
        ask_parent.abandoned: the call ended before question \(number) was answered. \
        Nothing you asked was lost — it is still outstanding in the dispatch's journal, and \
        asking the same question again picks up exactly where this left off rather than \
        asking a second time.
        """)
}

/// The questions this server has asked and not yet handed an answer back for.
///
/// An actor because two tool calls can be in flight at once and the mint has to
/// be atomic with the lookup: two concurrent identical asks that both minted
/// would put the same words in front of a person twice, which is the whole
/// thing this exists to prevent.
actor OpenQuestions {
    private var open: [String: Int] = [:]

    /// The number to wait on for these words: the one already open, or a fresh
    /// one minted inside this actor's own turn.
    ///
    /// The channel is passed IN rather than the minting being done outside and
    /// handed here, so the lookup and the mint are one turn on this actor. Two
    /// concurrent identical asks that both minted would put the same words in
    /// front of a person twice, which is the whole thing this exists to prevent.
    func number(for text: String,
                on channel: DeclarationChannel) -> Result<Int, DeclarationChannel.Refused> {
        if let already = open[text] { return .success(already) }
        do {
            let question = try channel.ask(text, token: channel.token)
            open[text] = question.number
            return .success(question.number)
        } catch {
            return .failure(error)
        }
    }

    /// The answer to these words reached the worker, so the next ask of them is
    /// a new question rather than a repeat of this one.
    func delivered(_ text: String) { open[text] = nil }
}

/// One report of how the run went, recorded or refused.
///
/// **IT DOES NOT END THE DISPATCH, and the reply says so out loud.** Cowork's
/// rule is that exactly one owner writes an ending and it is always the station
/// (ADR 018 clauses 4 and 5); that is what stops two claimants disagreeing about
/// what happened. A worker that could terminate itself by SAYING it had would be
/// a second claimant with the best possible view of its own case. So this
/// records a CLAIM, and the settlement still happens when the process exits —
/// the claim decides how that ending is judged and what it carried.
///
/// A worker cannot tell the difference from its side, which is the point: it
/// calls `finish` and carries on to its own exit exactly as it always did.
//: @use-case:dispatch.lifecycle.a_worker_reports_how_it_went_and_what_it_produced
private func reported(_ arguments: [String: Value],
                      through channel: DeclarationChannel) -> CallTool.Result {
    guard case let .string(word)? = arguments["outcome"],
          let outcome = WorkerDeclaration.Stop(rawValue: word),
          outcome != .needsInput else {
        // `needs_input` is deliberately not among them: a worker that needs an
        // answer is not finishing, it is waiting, and that is `ask_parent`'s
        // question rather than a way to end. Named here rather than silently
        // absent, so a worker that reaches for it learns which tool it wants.
        return refusal("finish.outcome: one of "
            + ChildTool.outcomes.joined(separator: ", ")
            + ". A worker that needs an answer has not finished — that is ask_parent")
    }
    guard case let .string(summary)? = arguments["summary"], !summary.isEmpty else {
        return refusal("finish.summary: what happened, in a few plain sentences, as a "
            + "non-empty string")
    }
    guard case let .array(listed)? = arguments["deliverables"] else {
        return refusal("finish.deliverables: what you produced, as an array. Empty if you "
            + "produced nothing, which is a real answer")
    }
    var deliverables: [WorkerDeclaration.Deliverable] = []
    for (index, entry) in listed.enumerated() {
        guard case let .object(fields) = entry,
              case let .string(name)? = fields["name"],
              case let .string(detail)? = fields["detail"] else {
            return refusal("finish.deliverables[\(index)]: an object with a `name` and a "
                + "`detail`, both strings")
        }
        deliverables.append(WorkerDeclaration.Deliverable(name: name, detail: detail))
    }
    do {
        try channel.declare(
            // The summary is carried as the statement's `reason`: they are the
            // same slot, the worker's own plain-words account of the ending, and
            // a second field meaning the same thing would be a second place for
            // a reader to look.
            WorkerDeclaration(stop: outcome, reason: summary, question: nil,
                              deliverables: deliverables, token: channel.token),
            token: channel.token)
    } catch {
        return refusal("\(error)")
    }
    // "WHEN THE WORK IS OVER" AND NOT "WHEN YOU EXIT", because a worker cannot
    // tell which it is and the two are not the same. A one-shot's exit settles
    // the dispatch; a session turn's exit is a turn boundary, and the dispatch
    // settles when the conversation does. The list is carried either way — it
    // accumulates across a conversation's turns (`ResumePerTurnConversation`) —
    // which is what makes the second half of this sentence true at all. Until
    // 2026-09-04 it was not: a session's turn-1 deliverables were read for the
    // verdict and then discarded.
    return CallTool.Result(content: [.text("""
        recorded: \(outcome.rawValue), with \(deliverables.count) \
        deliverable\(deliverables.count == 1 ? "" : "s"). THIS DID NOT END YOUR PROCESS: \
        cowork settles the dispatch when the work is over, and what you have just said \
        decides how that ending is judged and what it carried. Finish up and exit as you \
        normally would.
        """)])
}

private func refusal(_ message: String) -> CallTool.Result {
    CallTool.Result(content: [.text(message)], isError: true)
}
