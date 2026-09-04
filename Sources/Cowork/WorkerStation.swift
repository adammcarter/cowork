import CoworkKit
import Foundation
import MCP

/// THE SERVER A CHILD WORKER TALKS TO, and it is not the one its parent uses.
///
/// **Who starts it is the whole security story.** This is not spawned by
/// cowork; it is spawned by the WORKER, as one of the worker's own MCP servers,
/// exactly as that worker's row already spawns four others. So it inherits the
/// worker's environment — which cowork itself wrote — and that environment
/// already carries the dispatch identifier and the channel token. It therefore
/// knows which dispatch it speaks for without being told, and it cannot be
/// talked into speaking for another: a worker that passed a different id would
/// still be writing through a token this process read from its own environment.
///
/// **Nothing here can reach another dispatch.** There is no records store, no
/// configuration and no socket. The whole surface writes to one directory that
/// was made for one run, which is why a child holding these tools cannot cancel
/// a sibling, cannot start work, and cannot read anybody's transcript.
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
        return DeclarationChannel(
            directory: URL(fileURLWithPath: declare).deletingLastPathComponent(), token: token)
    }()

    let server = Server(name: "cowork-worker", version: coworkReleaseVersion,
                        capabilities: .init(tools: .init()))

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
        case .finish:
            return reported(request.arguments ?? [:], through: channel)
        case .ask:
            // DECLARED AND NOT BUILT, said by name — the difference between
            // "not implemented yet" and "you misspelled this" is exactly what
            // the configuration reader's own closed schema exists to keep, and
            // a tool that quietly did nothing would be worse than one that is
            // missing. `ask_parent` waits for an answer nothing yet sends, and
            // `finish` reports an outcome the declaration channel's vocabulary
            // does not yet carry. Both need the parent's side first.
            return refusal("""
                worker.not_built: \(tool.rawValue) is declared and not yet built. It needs \
                the parent's half — an answer to send back, and an outcome the record can \
                carry — and neither exists yet. Use tell_parent, which does work, and end \
                the way you always have.
                """)
        }
    }

    do {
        try await server.start(transport: StdioTransport())
    } catch {
        FileHandle.standardError.write(Data("cowork: \(error)\n".utf8))
        exit(74)   // EX_IOERR
    }
    await server.waitUntilCompleted()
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
    return CallTool.Result(content: [.text("""
        recorded: \(outcome.rawValue), with \(deliverables.count) \
        deliverable\(deliverables.count == 1 ? "" : "s"). THIS DID NOT END YOUR PROCESS: \
        cowork settles the dispatch when you exit, and what you have just said decides how \
        that ending is judged and what it carried. Finish up and exit as you normally would.
        """)])
}

private func refusal(_ message: String) -> CallTool.Result {
    CallTool.Result(content: [.text(message)], isError: true)
}
