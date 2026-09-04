import Foundation

/// `resume-per-turn` on the wire, written out once — the way `SessionProtocol`
/// writes out `cowork-session-v1`.
///
/// The two are drivers of the same kind and of opposite shapes, and the
/// contrast is the clearest way to say what this one is:
///
/// ```
///   cowork-session-v1     ONE PROCESS for the whole conversation. Turns go
///                         down a held stdin as framed JSON; results come back
///                         through a sealed journal; closing stdin ends it
///
///   resume-per-turn       ONE PROCESS PER TURN, and nothing alive between.
///                         A turn is the row's ordinary launch; its result is
///                         the row's own frozen verdict rule over that
///                         process's exit; the next turn is the same launch
///                         with `resume_args` substituted from the handle this
///                         one issued. Nothing to close
/// ```
///
/// **It authors no configuration and adds no key.** Every mechanism it uses —
/// `args`, `task_delivery`, `resume_args`, `continuation_field`, `verdict` — is
/// one a row already declares so that `resume` can continue a finished
/// dispatch. The claim it rests on is exactly that: a backend that can be
/// resumed once can be resumed per turn, and cowork learns nothing about any
/// product to do it. The session table still carries an identifier and bounded
/// numbers and no grammar.
public enum ResumePerTurnSession {

    /// Whether this dispatch is holding a conversation THIS driver runs.
    ///
    /// Asked of the record, because the record is where the driver was FROZEN:
    /// a configuration reload cannot change a live session's protocol, and a
    /// second process reads the driver off the file rather than out of its own
    /// snapshot.
    static func runs(_ record: DispatchRecord) -> Bool {
        record.session?.driver.identifier == SessionDriver.resumePerTurn.identifier
    }

    /// The ending a turn that issued nothing to continue with commits.
    ///
    /// **The alternative is the silent one, and it is the whole reason this
    /// ending has a name.** A reply launched with no handle starts a FRESH
    /// process: it answers fluently, remembers none of the conversation, and
    /// the caller is told their turn was delivered. Absent evidence is never
    /// filled in with success (ADR 001 clause 7), and "no handle came back" is
    /// absent evidence about a conversation.
    ///
    /// `failed` rather than `succeeded`, because the caller asked for a
    /// conversation and cowork cannot conduct one — reporting success would
    /// state that the thing they asked for happened. And `failed` rather than
    /// `cancelled`, though the reasoning that made a broken input channel
    /// `cancelled` applies (nothing about the worker went wrong): every
    /// cancellation carries a cause from a CLOSED vocabulary, none of the four
    /// describes this, and widening that vocabulary is a larger decision than
    /// this driver is owed. What the turn produced is still in the transcript.
    ///
    /// `exitCodeOnly` rather than `declared`: no worker declared anything. The
    /// process exited and cowork looked for a handle and did not find one.
    static let issuedNoHandle = Verdict(
        state: .failed,
        diagnostics: ["session.no-continuation-handle"],
        strength: .exitCodeOnly)

    /// The refusal a row that selects this driver without the contract earns.
    ///
    /// `resume_args` says how a handle goes back and `continuation_field` says
    /// where it is read from. `Descriptor.carriesContinuation` requires both,
    /// and a row with neither has selected a mechanism it cannot run.
    static let needsContinuation = "cli.session-driver-needs-continuation"
}

// MARK: What the registry holds between turns

/// One conversation's state, for the length of the conversation.
///
/// **In memory, and deliberately not on the record.** It is the same liveness
/// class as v1's held pipe: the process that opened the conversation is the one
/// that can carry a turn of it, and a second cowork over the same records root
/// already refuses by name rather than reframing (`TurnRefusal.driverUnavailable`).
/// Writing the handle into the record would imply a resumability across
/// processes that nothing else in the session model offers — and a handle is a
/// CAPABILITY, which ADR 003 clause 8 keeps out of what a reader is served.
struct ResumePerTurnConversation {
    /// Where this row reads its handle from, frozen with the dispatch.
    let field: String
    /// The three measured bounds, frozen at the launch beside the driver.
    let bounds: SessionBounds
    /// The handle the last completed turn issued. `nil` until turn 1 ends, and
    /// a turn that ends without one ends the session instead of clearing this.
    var handle: String?
    /// Everything every turn of this conversation has said.
    ///
    /// One dispatch is one sealed generation — a record carries a single
    /// `CaptureState` — so the conversation's output is APPENDED across its
    /// turns rather than replaced by whichever process happened to run last. A
    /// build that sealed only the final turn would lose the answer the caller
    /// asked for first, which on a three-turn conversation is two thirds of it.
    private var accumulated: CapturedOutput?

    /// Whether the capture of the guardian this process is still holding has
    /// already been folded in.
    ///
    /// **The one thing that makes appending idempotent**, and it was found by a
    /// mutation rather than by reasoning: a conversation is folded from the
    /// turns that reached a boundary plus the one that did not, and a `finish`
    /// arrives from `awaiting_input` — where the last turn DID reach a boundary
    /// and is already in. Folding the same guardian's rings again wrote the
    /// worker's final answer down twice, in a transcript with nothing anywhere
    /// to say it had not been given twice.
    ///
    /// True from a turn boundary until the next launch replaces the guardian.
    var lastTurnFolded = false

    /// WHAT THE TURNS OF THIS CONVERSATION HAVE REPORTED PRODUCING, in the
    /// order they reported it.
    ///
    /// It accumulates for the same reason `accumulated` does, and the defect it
    /// closes is the same one: a session worker that declared `succeeded` with
    /// deliverables on turn 1 of 3 had them read for the verdict and then
    /// discarded, while the tool's own reply had told it that what it said
    /// decides "what it carried". A dispatch is one record with one list, so the
    /// list is the conversation's rather than whichever process happened to run
    /// last.
    ///
    /// **Not bounded again here**, deliberately. The per-statement bound of 32
    /// exists because a worker could otherwise decide how much a reader spends;
    /// a TURN is minted by the caller replying and never by the worker, so this
    /// grows only as fast as the orchestrator itself chooses.
    private(set) var produced: [WorkerDeclaration.Deliverable] = []

    init(field: String, bounds: SessionBounds) {
        self.field = field
        self.bounds = bounds
    }

    /// Fold one finished turn's report into the conversation's own.
    mutating func produce(_ reported: [WorkerDeclaration.Deliverable]) {
        produced += reported
    }

    /// Everything this conversation reported producing, with the last turn's
    /// report folded in — what a settlement records.
    ///
    /// It ignores the last turn's report when that turn already reached a
    /// boundary, on exactly the rule and for exactly the reason `sealing(_:)`
    /// does: a `finish` or a `cancel` arriving from `awaiting_input` reaches
    /// settlement holding a guardian whose turn is long over and already
    /// counted, and counting it twice would hand a caller the same deliverable
    /// listed as though it had been made twice.
    func sealing(reported last: [WorkerDeclaration.Deliverable])
        -> [WorkerDeclaration.Deliverable]
    {
        lastTurnFolded ? produced : produced + last
    }

    /// Fold one finished turn's capture into the conversation's own.
    mutating func accumulate(_ turn: CapturedOutput?) {
        guard let turn else { return }
        guard let held = accumulated else {
            accumulated = turn
            return
        }
        accumulated = CapturedOutput(
            standardOutput: Self.joined(held.standardOutput, turn.standardOutput),
            standardError: Self.joined(held.standardError, turn.standardError))
    }

    /// The whole conversation's capture, with this turn's folded in — what a
    /// settlement seals.
    ///
    /// Takes the last turn rather than assuming it was already accumulated,
    /// because a settlement can arrive on a turn that never reached the turn
    /// boundary: a cancellation mid-turn, or a ceiling. And ignores it when it
    /// WAS already accumulated — a `finish` or a `cancel` from
    /// `awaiting_input`, where the guardian still held is one whose turn is
    /// long over and already counted.
    func sealing(_ last: CapturedOutput?) -> CapturedOutput? {
        guard !lastTurnFolded else { return accumulated }
        var whole = self
        whole.accumulate(last)
        return whole.accumulated
    }

    /// Two turns of one channel, in the order they were spoken.
    ///
    /// The counters ADD, because they are counts of what this dispatch's
    /// workers produced and there were simply several of them. The ending is
    /// the LAST one: a channel's ending describes how the capture stopped, and
    /// the only stop that is still true is the most recent.
    ///
    /// Bounded by keeping the TAIL when two turns together exceed what one ring
    /// may hold, and the surplus is counted as evicted — the same rule and the
    /// same accounting a single ring keeps, because a caller reading `status` is
    /// owed the distance from what the workers said rather than the distance
    /// from what cowork happened to still be holding (ADR 020).
    private static func joined(_ first: CapturedSource,
                               _ second: CapturedSource) -> CapturedSource {
        var bytes = first.bytes + second.bytes
        var evicted = first.bytesEvicted + second.bytesEvicted
        if bytes.count > Self.conversationBytes {
            let surplus = bytes.count - Self.conversationBytes
            bytes = bytes.suffix(Self.conversationBytes)
            evicted += UInt64(surplus)
        }
        return CapturedSource(bytes: bytes,
                              bytesRead: first.bytesRead + second.bytesRead,
                              bytesEvicted: evicted,
                              redactions: first.redactions + second.redactions,
                              ending: second.ending)
    }

    /// What one conversation's accumulated channel may hold.
    ///
    /// A bound of its own rather than the per-turn ring's, because the thing
    /// being bounded is different: a ring bounds one worker, and a conversation
    /// of many turns would otherwise be unbounded in the number of turns. Eight
    /// megabytes is generous for any conversation a person will hold and small
    /// enough that a station serving many of them is not measured in gigabytes.
    static let conversationBytes = 8 << 20
}

// MARK: Launching a turn

/// What this driver needs from the layer that can spawn.
///
/// Injected into the registry the way `TeardownRunner` is, and for the same
/// reason: the registry is the one authority over a dispatch's endings and it
/// must be able to start the next turn, but teaching it to build an invocation
/// would move the launch away from the component that owns every rule about
/// one — the workspace grant, the credential, the argv, the redaction.
public protocol SessionTurnLauncher: Sendable {
    /// Launch one turn of a conversation already under way: a fresh process,
    /// resumed on `handle`, carrying `message` by the row's own task delivery.
    ///
    /// Answers once the process exists and the registry holds a guardian for
    /// it, or with why it does not. It does NOT wait for the turn — a turn is
    /// watched by the session supervisor exactly as turn 1 is.
    func launchTurn(_ id: DispatchID, resuming handle: String,
                    carrying message: String) async -> SessionTurnLaunch
}

/// What became of an attempt to start a turn.
public enum SessionTurnLaunch: Equatable, Sendable {
    /// A process exists and the registry holds a guardian for it.
    ///
    /// `deliveredAtExec` is whether the message travelled in the process's own
    /// argv, where the exec IS the delivery and there is nothing left to settle
    /// separately. For a row that delivers on stdin it is false and the
    /// transfer stays `pending` until the turn ends — which is the honest
    /// answer, because a write cowork has not watched complete is not one it
    /// may call complete.
    case launched(deliveredAtExec: Bool)
    /// Nothing is running. The reason travels because the ending it produces
    /// has to say which half failed — a row that has since become unrunnable
    /// and a spawn that failed are different facts to the person reading it.
    case failed(String)
}
