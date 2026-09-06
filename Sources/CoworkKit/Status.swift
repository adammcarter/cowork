/// How much of the task a reader wants back — the whole of what `status`'s
/// `detail` argument selects between.
///
/// TWO SPELLINGS AND NO THIRD, in one place, because the tool's schema, its
/// refusal and the pointer the reply carries all have to agree about what they
/// are. Three copies of two strings is how a caller is offered a value the
/// handler does not read.
///
/// `statusOnly` is the DEFAULT, and it is what saying nothing has to mean: a
/// caller that mistyped what it wanted must meet a refusal rather than be handed
/// the head and told nothing, or it will believe it is holding the whole task
/// and act on 280 characters of it.
///
/// Declared on `status` ALONE. `wait`, `cancel` and `finish` share `reported()`
/// so they get the bounded head, the counts and the pointer for free — but they
/// do not gain the argument, because `list`'s bounded preview is honest only
/// while the exact text is behind ONE tool, and `wait` is polled hardest of the
/// four.
public enum TaskDetail: String, CaseIterable, Sendable {
    /// The bounded head, its counts and the pointer. What saying nothing means.
    case statusOnly = "status_only"
    /// The same reply, and the exact task last behind a fence.
    case withFullTask = "with_full_task"
}

/// What cowork will tell a caller about one dispatch (ADR 016 clause 2).
///
/// It reports what the record knows and, just as importantly, marks what
/// cowork has not looked at. ADR 001 clause 7: containment nobody established
/// is said out loud as such; output that has not settled is `pending`, not
/// complete. Absent evidence is never filled in with success.
public struct DispatchStatus: Equatable, Sendable {
    public let id: DispatchID
    public let backend: String
    /// What whoever handed the work over said it was for. `nil` for a record
    /// written before intents existed — never a summary this type derived from
    /// the task, which is a question only the caller can answer.
    public let intent: String?
    /// The accepting process's birth observation, read from the record only.
    public let origin: DispatchOrigin?
    /// The task, exactly as it was given. Here because `list`'s recognition
    /// story depends on it: a list row carries a bounded PREVIEW and sends a
    /// caller here for the exact text — two dispatches sharing a whole preview
    /// and a byte length are told apart nowhere else. A bounded preview is
    /// only an honest answer while the exact text is somewhere a caller can
    /// go for it.
    ///
    /// **It is rendered as a bounded head by default and whole only when asked
    /// for by name.** The exact text is still reachable and still reachable from
    /// exactly one tool, so `list`'s claim holds literally; what changed is that
    /// a reader is no longer handed a median 2,905 characters of it on every
    /// poll, by four tools that share one renderer.
    public let task: String
    /// Where the worker was put before `exec`. Not where it is: cowork's reach
    /// ends at `exec` and the executable may `chdir` immediately after.
    public let workspace: ResolvedWorkspace?
    public let state: DispatchState
    /// How it ended, with the strength of that judgement. `nil` while running.
    public let verdict: Verdict?
    public let containment: Containment
    public let outputSettlement: OutputSettlement
    /// What the worker said. `nil` while it is still saying it.
    public let output: RetainedOutput?
    /// Usage evidence the record carries. `nil` preserves the silence of
    /// records written before usage evidence existed.
    public let usage: UsageEvidence?
    /// The conversation this dispatch is holding, if it is holding one. `nil`
    /// for every one-shot dispatch, which has no turn to report and must not be
    /// given one.
    public let session: LiveSession?
    /// The standing prose this dispatch was given, and every stage of carrying
    /// it that cowork OBSERVED. `nil` for a dispatch nobody handed any.
    public let standing: StandingEvidence?
    /// What this dispatch froze about continuing. `nil` for a row that declares
    /// no continuation mechanism, which is most of them.
    public let continuation: ContinuationEvidence?
    /// The handle this dispatch's worker ISSUED, as the record kept it.
    ///
    /// Carried on the projection so `continuationLines` can ask the one door
    /// the same question `resume` asks it, and RENDERED NOWHERE — a handle is a
    /// capability, and ADR 003 clause 8 and ADR 016 clause 2 both say `status`
    /// never returns one. It decides only the presence words and the verdict.
    public let continuationHandle: String?
    /// The model this dispatch named, read off the route the record kept.
    /// `nil` for a dispatch that named none.
    ///
    /// A caller looking at five live dispatches against one row needs the model
    /// as a value it can read off, not as a substring it has to re-split out of
    /// a backend name — and an exact-name CLI dispatch to `[cli."zen/big-pickle"]`
    /// is precisely the row where a reconstructed one would look plausible and
    /// be a model nobody chose.
    public let model: String?
    /// How hard this dispatch was told to think, or `nil` where nobody said.
    /// Beside the model and read the same way: absent means the caller named
    /// none, never that cowork chose one quietly.
    public let effort: String?
    /// How this dispatch's worker was held: whether it dies with the session
    /// that started it, or outlives it.
    ///
    /// Reported on EVERY dispatch and never only on the detached ones, because
    /// its absence would be the more misleading answer: a caller who asked to
    /// detach and was silently attached — or the reverse — has no other way to
    /// find out until a session dies, and by then the answer is a missing
    /// worker rather than a line they could have read.
    public let attachment: WorkerAttachment
    /// What the workspace grant BOUGHT on the transport that ran — a starting
    /// directory, or a boundary the tool surface enforces. `nil` where no grant
    /// was made, and where a pre-route record cannot say which transport ran.
    ///
    /// Derived at construction from the route and the grant together, for the
    /// same reason `model` is: a reader that re-derived it from the backend
    /// NAME would be reconstructing, and reconstruction can disagree with what
    /// actually ran.
    public let workspaceSemantics: WorkspaceSemantics?
    /// Whether COWORK created this dispatch's directory, the teardown the
    /// caller declared, and what happened about it — the three facts the
    /// teardown lines are derived from. Every line they produce is
    /// conditional on `teardown` being declared, which is what keeps an
    /// ordinary record rendering byte-identical to today.
    public let provisioned: Bool
    public let teardown: TeardownDeclaration?
    public let teardownFact: TeardownFact?
    /// The configuration snapshot that ADMITTED this dispatch, read off the
    /// record (ADR 005 clause 8). `nil` for a record whose writer had none,
    /// which renders no line at all rather than a word claiming a snapshot.
    public let configurationSnapshotRevision: String?
    /// WHICH TEMPLATE composed this dispatch's task, read off the record
    /// (ADR 013 clause 6). `nil` for a dispatch nobody started through a role
    /// tool, which renders no line at all — a word here would be cowork naming
    /// a template that never existed.
    public let role: RoleProvenance?
    /// Whether the run doing the READING is the run that owns this record —
    /// the one fact that tells a teardown which began and has not finished
    /// apart from one whose run is gone. False when either side has no epoch,
    /// which is the truthful reading: a reader that cannot say the work is
    /// its own must not claim anything is still happening.
    public let ownedByTheReadingRun: Bool
    /// WHAT THE WORKER REPORTED PRODUCING, read off the record.
    ///
    /// Empty for every dispatch whose worker reported nothing, and for every
    /// record sealed before there was anywhere to report it. Never derived: what
    /// a run produced is a question only the worker can answer, and a reader
    /// that scraped it out of a transcript would be inventing the report this
    /// field exists to make unnecessary.
    public let deliverables: [WorkerDeclaration.Deliverable]
    /// What ONE read of the live mirror established, or `nil` when nothing was
    /// read — because the dispatch has ended, because there is no mirror, or
    /// because the reader had no way to look at one.
    ///
    /// `nil` renders no liveness lines at all. A reader that cannot look must
    /// say nothing rather than report `no output yet` about a worker nobody
    /// looked for, which would be cowork stating what it never established.
    public let liveness: MirrorLiveness?
    /// WHAT THE WORKER SAID AND WHAT IT IS WAITING TO BE TOLD, or `nil` when
    /// nothing was read — because it never used the channel, or because the
    /// reader had no records root to look under.
    ///
    /// `nil` renders no worker block at all, on the same rule `liveness` keeps.
    /// A count of zero on every dispatch would be the ordinary case charged to
    /// every reader of every record.
    public let worker: WorkerConversation?
    /// The worker the record holds, for when it began. Nil until spawned.
    public let recordedWorker: RecordedWorker?

    /// Written out rather than left to the memberwise one, so `model` and the
    /// teardown facts can be DEFAULTED: a dispatch that named none is the
    /// ordinary case, and every caller that predates them saying nothing is
    /// exactly right.
    public init(id: DispatchID, backend: String, intent: String? = nil, task: String,
                /// How the worker was held. Defaulted to `attached`, so every
                /// caller that predates this saying nothing is exactly right —
                /// their workers all died with their session.
                attachment: WorkerAttachment = .attached,
                workspace: ResolvedWorkspace?, state: DispatchState, verdict: Verdict?,
                containment: Containment, outputSettlement: OutputSettlement,
                output: RetainedOutput?, session: LiveSession?,
                standing: StandingEvidence?, continuation: ContinuationEvidence?,
                continuationHandle: String? = nil,
                usage: UsageEvidence? = nil,
                model: String? = nil,
                effort: String? = nil,
                workspaceSemantics: WorkspaceSemantics? = nil,
                provisioned: Bool = false,
                teardown: TeardownDeclaration? = nil,
                teardownFact: TeardownFact? = nil,
                ownedByTheReadingRun: Bool = false,
                configurationSnapshotRevision: String? = nil,
                role: RoleProvenance? = nil,
                origin: DispatchOrigin? = nil,
                /// What the worker reported producing. Defaulted to none, so
                /// every caller that predates the report saying nothing is
                /// exactly right — theirs had nowhere to report it.
                deliverables: [WorkerDeclaration.Deliverable] = [],
                liveness: MirrorLiveness? = nil,
                /// What the worker said and what it is waiting to be told.
                /// Defaulted to nothing, so every caller that predates the
                /// child's own surface saying nothing is exactly right.
                worker: WorkerConversation? = nil,
                recordedWorker: RecordedWorker? = nil) {
        self.deliverables = deliverables
        self.worker = worker
        self.recordedWorker = recordedWorker
        self.intent = intent
        self.origin = origin
        self.liveness = liveness
        self.role = role
        self.configurationSnapshotRevision = configurationSnapshotRevision
        self.id = id
        self.backend = backend
        self.attachment = attachment
        self.task = task
        self.workspace = workspace
        self.state = state
        self.verdict = verdict
        self.containment = containment
        self.outputSettlement = outputSettlement
        self.output = output
        self.usage = usage
        self.session = session
        self.standing = standing
        self.continuation = continuation
        self.continuationHandle = continuationHandle
        self.model = model
        self.effort = effort
        self.workspaceSemantics = workspaceSemantics
        self.provisioned = provisioned
        self.teardown = teardown
        self.teardownFact = teardownFact
        self.ownedByTheReadingRun = ownedByTheReadingRun
    }

    /// Whether cowork established that the dispatch left nothing running.
    ///
    /// The record's own vocabulary, case for case. Two sets that disagreed
    /// would need a translation, and a value with nowhere to land is a value
    /// answered with the nearest one that fits.
    ///
    /// `clean` exists now because the discovery of ADR 022 clause 7 does: the
    /// verifier searches by exec-time mark, spawn ledger and group membership
    /// after every CLI ending, so the word can finally be earned. It stays as
    /// narrow as clause 11 defines it — the declared mechanisms ran and found
    /// no verified survivor, which is a report about a search and never a proof
    /// that no helper exists.
    public enum Containment: String, Equatable, Sendable {
        /// Nobody has finished with this dispatch, so the question is still
        /// open. Different from `unchecked`, which says it was closed without
        /// being asked, and a caller waits on one and not the other.
        case pending
        /// Nobody looked, and nobody is going to.
        case unchecked
        /// The declared discovery mechanisms ran and found no verified
        /// survivor. Narrow on purpose (ADR 022 clause 11).
        case clean
        /// A worker MAY STILL BE RUNNING. The one value here that asks a caller
        /// to do something about it.
        case fault
    }

    /// Whether everything the worker said has been captured and stored.
    public enum OutputSettlement: String, Equatable, Sendable {
        /// Not finished, or never started. A terminal dispatch does not imply
        /// its output has drained (ADR 018 clause 10).
        case pending
        case complete
        /// Written down and visible to every reader, with the flush that would
        /// prove it survives a power cut left uncompleted. Its own answer
        /// because ADR 018 clause 17 keeps durability and settlement separate:
        /// `complete` vouches for something nothing here can vouch for, and
        /// `fault` throws away an answer that is probably fine.
        case persistenceUncertain = "persistence_uncertain"
        /// The evidence is not coming. Said so a caller stops waiting for it.
        case fault
    }
}

public extension DispatchStatus {
    /// What a caller is told, as lines of `key: value`.
    ///
    /// Here rather than in the transport because it is a set of decisions —
    /// which facts appear, in what order, and how absence is spelt — and a
    /// decision made inside the MCP layer is one no test below the transport
    /// can reach.
    ///
    /// **HOW TO READ A FENCE, AND IT IS THE SAME RULE AS `next:` BEING LINE ONE.**
    /// A reply ends in fenced blocks, and every one of them but the liveness
    /// block renders SOMEBODY ELSE'S BYTES, verbatim and multi-line. So a caller
    /// can write the literal line `--- liveness ---` into its standing prose, and
    /// a worker can write it onto stdout, and a task can carry it.
    ///
    /// The order is load-bearing and it is this:
    ///
    /// ```
    ///   --- stdout ---     the worker's, banner COWORK'S     ┐ read by taking
    ///   --- stderr ---     the worker's, banner COWORK'S     ┘ the FIRST
    ///   --- standing ---   the caller's prose, verbatim
    ///   --- liveness ---   COWORK'S OWN, and never rendered  ┐ read by taking
    ///   --- task ---       the caller's task, verbatim       ┘ the LAST
    /// ```
    ///
    /// **A banner is trustworthy only if nobody else's bytes can precede it, or
    /// only if nobody else's bytes can follow it.** Those are the two rules and
    /// there is no third. The liveness fence and the task fence are safe by being
    /// LAST — nothing of cowork's is written below them, which is why a consumer
    /// strips the exact task first and then takes the LAST occurrence of the
    /// fence it wants. The two channel banners are safe by being FIRST: nothing a
    /// caller supplied is rendered above them, so a consumer takes the FIRST
    /// occurrence and gets cowork's.
    ///
    /// The channel banners were SANDWICHED until 2026-08-16 and so were safe
    /// under neither rule. Measured against the built binary: standing prose
    /// carrying the line `--- stdout ---` put the caller's own text where every
    /// reader here looks for the worker's, and nothing in the reply looked wrong
    /// while it did — a forgery spelt in cowork's own words is indistinguishable
    /// from cowork's own block by construction. Measured too: the first draft of
    /// the test that proves the liveness rule was itself satisfied by the forged
    /// block.
    ///
    /// Same shape as the control region at the top. `next:` is trustworthy
    /// because nothing can get above line one.
    var rendered: String { rendered(after: nil) }

    // MARK: What the worker reported producing
    //
    // A separate block on purpose. Everything about deliverables that reaches a
    // caller is decided in this one function, so the answer above states it as a
    // single line and nothing else in this file has an opinion about it.

    /// The lines that say what a worker produced, or none at all.
    ///
    /// ```
    ///   deliverable: Sources/Parser.swift
    ///   deliverable-detail: the recursive-descent parser
    ///   deliverable: branch parse-it
    ///   deliverable-detail: pushed, 4 commits
    /// ```
    ///
    /// **Two keys rather than one joined line, and a nested list rather than a
    /// repeated key.** The text has to keep the pairs adjacent AND the structure
    /// has to keep them apart: an agent reading `deliverables[1].name` must not
    /// have to split `name — detail` back out of a sentence a worker wrote,
    /// which is the natural-language parsing this whole channel exists to avoid.
    /// A nested list gives both off the same entries.
    ///
    /// **`.line` spacing rather than `.block`.** Every other fact in a status
    /// reply is one line, and a blank line in the middle of it would split a
    /// reply readers already scan as a flat list of `key: value`.
    ///
    /// **ESCAPED, both halves.** These are a WORKER'S bytes on lines that
    /// promise the exact value, so a name carrying a newline could otherwise
    /// open a line of cowork's — the same rule `backend:` was moved onto, for
    /// the same reason. The structure carries the raw text, because an agent
    /// asked for data and an escaped path names nothing.
    ///
    /// NOTHING AT ALL for a dispatch that reported none. A heading over an empty
    /// list would be cowork claiming a worker was asked and said nothing, about
    /// every dispatch that never used the tool.
    static func produced(_ deliverables: [WorkerDeclaration.Deliverable]) -> [Answer.Entry] {
        guard !deliverables.isEmpty else { return [] }
        return [.list("deliverables", deliverables.map {
            Answer([.field("deliverable", .escaped($0.name)),
                    .field("deliverable-detail", .escaped($0.detail))])
        }, spacing: .line)]
    }

    /// The schema for one row of that list, stated beside the renderer that
    /// produces it — the rule this file's whole schema keeps.
    static var producedSchema: AnswerSchema.Property {
        .init("deliverables", .list(AnswerSchema([
            .init("deliverable", .string, required: true),
            .init("deliverable-detail", .string, required: true),
        ])))
    }

    /// The most `Character`s of a task the head carries. The user's number, and
    /// recognition is the head's only job — 280 characters is enough of a task
    /// to know which one it is.
    static let taskHeadCharacters = 280
    /// The most escaped BYTES the head may occupy.
    ///
    /// 280 characters escaped worst case is 280 × 10 = 2,800 bytes —
    /// `\u{10FFFF}` is the largest token — so for ordinary text the character
    /// bound always binds first and this one only ever fires inside a
    /// multi-scalar grapheme. That is the intent rather than an accident of the
    /// numbers: characters govern the normal case, bytes govern the pathological
    /// one, and the reply says which of the two stopped it.
    static let taskHeadBytes = 4096

    /// The same rendering, plus what a `wait` established by holding to its
    /// ceiling — which is a fact only `wait` holds and no reader of the record
    /// can recover.
    ///
    /// A parameter rather than a second rendering in the transport, on the rule
    /// this file already keeps: what a caller is told is decided where it can be
    /// tested without one.
    ///
    /// `includingExactTask` is the second such parameter and it is the whole of
    /// what `status(detail: "with_full_task")` buys. Here rather than in the
    /// transport for the same reason: WHERE the exact bytes go in the reply is a
    /// decision, and it is the decision the escaping story rests on.
    func rendered(after expiry: WaitExpiry?, includingExactTask: Bool = false) -> String {
        answer(after: expiry, includingExactTask: includingExactTask).text
    }

    /// The same reply as the ONE VALUE both views come off.
    ///
    /// This function is where the bytes above were decided, and it still is:
    /// `rendered` is a fold over what it returns. What changed is that each
    /// decision is now stated as an ENTRY rather than as an interpolated line,
    /// so the structured answer is a second walk over the same entries instead
    /// of a second walk over the same fifty conditions. There is nowhere left to
    /// put a field that reaches one view and not the other.
    func answer(after expiry: WaitExpiry?, includingExactTask: Bool = false) -> Answer {
        // THE CONTROL REGION, and it is FIRST because position is the only
        // defence there is. A caller's own task is rendered by this function
        // verbatim, so "above the stdout fence" is a place an attacker reaches;
        // the first line is not. Nothing below line one is cowork instructing
        // anybody, and every reader in this repository is written that way.
        //
        // Position is a TEXT defence and has no structural analogue, and does
        // not need one: a key in an object is a key, and a task cannot forge
        // one. The ordering below is therefore still exactly the text's.
        var lines: [Answer.Entry] = []
        if let nextCall { lines.append(.field("next", .exact(nextCall))) }
        // TWO QUESTIONS, and the state alone was never the whole of it. A
        // dispatch that has not ended is a dispatch that MIGHT be watchable;
        // whether there is a mirror to watch is decided by `rendered(for:)`,
        // which asks the records root the command itself will resolve against.
        // An endpoint dispatch is never mirrored, so it is told nothing here
        // rather than handed a command that resolves nothing and exits 66 in
        // silence.
        if !state.isTerminal {
            lines += MonitorDirective.entries(for: id)
        }
        lines.append(.field("id", .escaped(id.value)))
        // The dispatch a directive is about, named beside it. It is NOT an
        // omission control and must never be sold as one: `next-for` without
        // `next` is *defined* as "no call advances this one", so the omission it
        // would be meant to catch is once again the intended encoding. It is
        // here because naming the dispatch is worth having on its own.
        lines.append(.field("next-for", .escaped(id.value)))
        lines.append(.field("state", .exact(state.rawValue)))
        // ESCAPED, and it did not have to be until this slice. This line was
        // `backend: \(backend)` interpolated with no renderer anywhere near it
        // — safe for exactly as long as a backend name was a TOML table key,
        // which could never have carried a newline into a snapshot. The moment
        // `record.backend` is `zen/` plus whatever a caller typed, that stops
        // being true and a model could write a whole line of cowork's:
        //
        //     backend: zen/big-pickle
        //     state: succeeded          ← the caller wrote this
        //
        // A safe name passes through byte-identical, so an unremarkable backend
        // renders exactly as it always did.
        lines.append(.field("backend", .escaped(backend)))
        // EXACT and not escaped: this is one of two words from a closed
        // vocabulary, never anything a caller supplied.
        lines.append(.field("workers", .exact(attachment.rawValue)))
        // The model as a FACT OF ITS OWN, and only when there is one. A caller
        // watching five dispatches against one row reads it off here rather
        // than re-splitting a name — and a `model:` line on a dispatch that
        // named none would be cowork stating something the caller never
        // supplied.
        if let model {
            lines.append(.field("model", .escaped(model)))
        }
        // Beside the model, on the same rule: shown only where a caller named
        // one, because a line on a dispatch that named none would be cowork
        // stating something nobody supplied.
        if let effort {
            lines.append(.field("effort", .escaped(effort)))
        }
        // WHICH SNAPSHOT ADMITTED THIS, under the same key `capabilities` and
        // `hands` already open with, so a caller comparing a finished dispatch
        // against the snapshot a server is holding now compares rather than
        // translates (ADR 005 clause 8). Off the RECORD, frozen at admission:
        // a line derived from today's configuration would agree with
        // `capabilities` for ever and be wrong in exactly the case a caller
        // asks the question for.
        //
        // ABOVE the task, deliberately, and that is the same rule `id`,
        // `state` and `backend` are placed by: the task is somebody else's
        // bytes rendered verbatim, so a task carrying a newline can write a
        // line that looks like this one — and every reader here takes the
        // FIRST statement of a key, which a forgery below can no longer be.
        //
        // No line at all for a record that names none, because a word here
        // would be cowork stating a snapshot nobody wrote down.
        //
        // ESCAPED, where `capabilities` and `hands` render the same key raw,
        // and the difference is real rather than an inconsistency: those two
        // derive the value in the same breath they print it, and this one reads
        // it off a file. Nothing validates the shape of a revision on the way
        // back in, so a hand-edited or damaged `record.json` is a value that
        // could otherwise write a whole line of cowork's — the same reason
        // `backend:` stopped being interpolated bare. A well-formed digest has
        // no character to escape and passes through byte-identical, so the
        // three surfaces still compare without translating.
        if let configurationSnapshotRevision {
            lines.append(.field("configuration-snapshot-revision",
                                .escaped(configurationSnapshotRevision)))
        }
        if let origin {
            lines += DispatchOrigin.entries(of: origin)
        }
        lines += WorkerStart.entries(of: recordedWorker)
        // WHICH TEMPLATE composed this task (ADR 013 clause 6), off the record
        // and frozen at admission. The DIGEST is what makes it worth reading: a
        // name alone answers "which template was this?" with whatever the file
        // says today, so a role edited afterwards would rewrite the history of
        // every dispatch it started.
        //
        // ABOVE the task, for the reason the snapshot revision is: the task
        // below is somebody else's bytes rendered verbatim, and every reader
        // here takes the FIRST statement of a key.
        //
        // Escaped, because both values come off a file and nothing validates
        // their shape on the way back in. A role name this build would serve
        // has no character to escape and passes through byte-identical.
        if let role {
            lines.append(.field("role", .escaped(role.name)))
            lines.append(.field("role-origin", .escaped(role.origin.rawValue)))
            lines.append(.field("role-digest", .escaped(role.digest)))
        }
        // Said, not omitted: an absent line reads as a workspace nobody
        // recorded, and applying no directory action is a choice somebody made.
        //
        // NOT "unconfined". That word describes the worker's AUTHORITY — that
        // it is loose on the machine by grant — and cowork established nothing
        // of the kind. What it did is narrower and duller, and it is all it may
        // say: it applied no directory-changing action, and whatever the worker
        // can reach it could reach anyway.
        lines.append(.field("workspace",
                            workspace.map { Answer.Scalar.exact($0.path) }
                                ?? .exact("none applied")))
        // The path alone conflated two different grants. A local worker and an
        // endpoint handed the same directory rendered identically, while only
        // one of them is enforced by anything — so the line that reads as
        // containment was the one that promised least.
        //
        // Conditional, and silent in exactly the two cases where a value would
        // be invented: no grant, and a record from before routes were written
        // down. A guessed boundary is worse than an absent one.
        if let workspaceSemantics {
            lines.append(.field("workspace-semantics", .exact(workspaceSemantics.rawValue)))
        }
        if let expiry {
            // What the CALL established, not what the record says. A wait that
            // reaches its ceiling has learned something it did not know when it
            // started — this worker was still there after the whole limit — and
            // handing back the reply it gave last time would be cowork failing
            // to use a fact it had just acquired. The count is what makes a
            // repeat legible as a repeat; cowork still does not decide when a
            // caller should give up, because it has no basis to.
            lines.append(.field("wait-expired-after",
                                .exact("\(expiry.limit.components.seconds)s")))
            lines.append(.field("waits-expired", .count(expiry.count)))
        }
        // A live worker with an entirely silent reply is the stranding this
        // whole feature exists to end. It is a REQUIREMENT and never a call:
        // `reply` needs a message only the caller can supply and an
        // `expected_turn_id` it refuses without, so a directive here would be an
        // instruction no agent could carry out.
        if state == .awaitingInput {
            lines.append(.field("awaiting-input",
                                .exact("the message is the caller's to give — "
                                       + "cowork has no basis to compose one")))
        }
        // What the worker said about stopping, in the worker's own words.
        // Cowork knows it stopped and what it said; that no cowork call could
        // advance this, and that a person is the right actor, are both
        // inventions and neither is here.
        if let declaredStop {
            // FOLDED for the text and RAW for the structure, on the rule every
            // other caller value here keeps: the fold exists because a newline
            // turns a value into a field, and a structured member cannot be
            // turned into one.
            lines.append(.field(declaredStop.key,
                                .folded(declaredStop.reason)))
        }
        // WHAT THE WORKER ITSELF SAID AND ASKED, in one block of its own so
        // that this function has one line about it and the rules live where
        // they can be read. See `workerLines`.
        lines += workerLines
        // THE TASK, AS A BOUNDED HEAD AND THE COUNTS THAT SAY WHAT IS MISSING.
        //
        // This was `task: \(task)` — the whole task, raw and unbounded, on every
        // reply, and `reported()` is shared by `status`, `wait`, `cancel` and
        // `finish`, of which `wait` is polled hardest. Measured over 603 real
        // records the median task is 2,905 `Character`s and the largest is
        // 24,370; measured against the built binary the largest reply was 24,835
        // characters of which 24,376 — 98.2% — was the task, paid again on every
        // poll. A bounded head is what makes reading a dispatch back cost the
        // same whatever it was asked to do.
        //
        // The old `task:` key is REMOVED and NEVER aliased, which is the ruling
        // `list` already settled for itself
        // (`use-cases/dispatch-enumeration.yml:1009`): a truncated value under an
        // operational-looking key is a working trap for any machine consumer that
        // copies it back, and it springs on exactly the one task that was long
        // enough to be cut.
        //
        // AND IT CLOSES THE FORGERY THIS FUNCTION USED TO ADMIT TO. The comment
        // here said a task "can forge or hide the fields still rendered below
        // it — pre-existing and tracked on its own", and it was true: measured,
        // the first `verdict:` a reader took off a default reply was the
        // CALLER'S. The head goes through the shipped renderer, so a newline
        // arrives as a visible `\u{A}` and cannot open a line; the exact bytes,
        // when they are asked for, go genuinely last where there is nothing
        // below them to forge. Neither is a separate fix — both fall out of
        // bounding the head.
        // AHEAD OF THE TASK, because it is the one line here written for a
        // person rather than for the worker — and rendered, because it is
        // another caller's text arriving in a reply an orchestrating model
        // reads. `none supplied` is the renderer's own word for a record from
        // before intents existed; an absent line would read as a build that
        // does not report them.
        lines.append(.field("intent-display",
                            intent.map { Answer.Scalar.escaped($0) }
                                ?? .exact("none supplied")))
        let head = RenderedField.BoundedHead(task, characters: Self.taskHeadCharacters,
                                             within: Self.taskHeadBytes)
        lines.append(head.displayEntry("task"))
        // Each of the three a FACT OF ITS OWN a caller reads off, never
        // arithmetic it has to do over two other values. A caller whose view is
        // complete is TOLD so — `0` and `none` are stated rather than implied —
        // because making it compare numbers to find out is how a truncated task
        // gets acted on as a whole one.
        lines.append(.field("task-characters", .count(task.count)))
        lines.append(.field("task-elided-characters",
                            .count(task.count - head.charactersRepresented)))
        lines.append(.field("task-bound-by", .exact(head.boundBy.rawValue)))
        // THE CALL that fetches the exact text, ready to send, in the grammar
        // `next:` already uses. Prose a caller has to compose a call FROM is how
        // two callers compose two different calls. It names `dispatch_status`
        // however this reply was produced, because that is the tool that answers
        // — prior
        // art for a reply naming another tool is the monitor's terminal block at
        // `LiveMirror.swift:413`.
        lines.append(.field("task-info",
                            .exact(Self.call(CoworkTool.status.name,
                                             ["id": id.value,
                                              "detail": TaskDetail.withFullTask.rawValue]))))
        // The conversation, before the ending, because a caller reading a live
        // session is reading it to decide what to say next.
        if let session {
            // Which protocol this worker is speaking, in words a person reads,
            // and then the two facts that make the word checkable: a mutable
            // name alone cannot say which reviewed version was frozen, and the
            // fingerprint is what proves exact compatibility to a process that
            // never held the driver.
            lines.append(.field("session-driver", .exact(session.driver.identifier)))
            lines.append(.field("session-driver-version", .exact(session.driver.version)))
            lines.append(.field("session-driver-fingerprint",
                                .exact(session.driver.fingerprint)))
            lines.append(.field("current-turn", .count(session.currentTurn)))
            if let last = session.lastSuccessfulTurn {
                lines.append(.field("last-successful-turn", .count(last)))
            }
            if let transfer = session.inputTransfer {
                lines.append(.field("input-transfer", .exact(transfer.rawValue)))
            }
            // The turn a caller must NAME to answer this session, and only
            // while there is one to answer. There is no absent, zero, wildcard
            // or latest shortcut, so a caller reads the number here and hands
            // exactly it back.
            if state == .awaitingInput {
                lines.append(.field("awaiting-reply-to-turn", .count(session.currentTurn)))
            }
        }
        if let verdict {
            // The word AND its strength, on one line and in one member. Splitting
            // them apart in the structure alone would be the structured view
            // making a decision the text does not, which is exactly the drift
            // this whole seam exists to make impossible.
            lines.append(.field("verdict",
                                .exact("\(verdict.state.rawValue) "
                                       + "(\(verdict.strength.rawValue))")))
            // The cause the word cannot carry alone. Rendered as its own lines
            // rather than folded into the verdict, because a caller branches on
            // them: `timed_out` does not mean the worker computed too long, and
            // `cancelled` has never meant only that somebody asked.
            switch verdict.cause {
            case let .timedOut(limit, phase):
                lines.append(.field("timeout-limit", .exact(limit.rawValue)))
                if let phase {
                    lines.append(.field("timeout-phase", .exact(phase.rawValue)))
                }
            case let .cancelled(cause):
                lines.append(.field("cancellation-cause", .exact(cause.rawValue)))
            case .none:
                break
            }
            // One diagnostic per line: they are separate observations, and
            // joining them loses where one ends and the next begins. An ARRAY in
            // the structure for the same reason — a JSON object cannot hold one
            // key twice, and a caller reading the third diagnostic must not have
            // to count lines for it.
            lines.append(.repeated("diagnostic",
                                   verdict.diagnostics.map { Answer.Scalar.exact($0) }))
        }
        // WHAT THE WORKER SAID IT PRODUCED, beside the verdict it reported it
        // with. Its own function immediately below, rather than fifteen lines
        // inlined here, so the block is one call a merge cannot tangle.
        lines += Self.produced(deliverables)
        // What cowork DID about the caller's standing prose, and never what the
        // worker read. Round 1 finding 3: the record carries the stages cowork
        // actually observed and stops there, so `delivered` and `received` stay
        // reserved for a proof it holds — and it holds none for a CLI worker.
        if let standing {
            // The size beside the fact, rather than a bare token and a separate
            // count. It is what lets a later reader tell rules that were in
            // force apart from a caller whose prose was quietly dropped.
            lines.append(.pair("standing.requested", .count(standing.requestedBytes)))
            // The path too, because it is the one thing that makes the claim
            // checkable: a reader can go and see whether the prose is still
            // there, and against what the worker was launched with.
            if let claim = standing.claim {
                lines.append(.pair("standing.written", .exact(claim.path)))
            }
            switch standing.carriage {
            case .argv:
                lines.append(.pair("standing.offered", .exact("argv")))
                // ALWAYS, for the CLI carrier. Cowork cannot see a file being
                // opened, and prose an agent never read looks exactly like
                // prose that did not help.
                lines.append(.pair("standing.load", .exact("unverified")))
            case .request:
                // A DIFFERENT claim rather than a stronger one: it is about the
                // request cowork sent, so it borrows neither the CLI carrier's
                // word nor its uncertainty.
                //
                // A bare token, and its PRESENCE is the whole fact — so the
                // structure states it as `true` rather than as an empty value,
                // which would read as something nobody supplied.
                lines.append(.marker("endpoint.standing-in-request"))
            case .none:
                break
            }
            if let cleanup = standing.cleanup {
                lines.append(.pair("standing.cleanup", .exact(cleanup.rawValue)))
            }
        }
        // Also said out loud: "nobody looked" is not nothing (ADR 001 clause 7).
        lines.append(.field("containment", .exact(containment.rawValue)))
        lines.append(.field("output", .exact(outputSettlement.rawValue)))
        // WHICH ANSWER THIS SURFACE IS SERVING, in the same word `output` uses
        // for the same question.
        //
        // `status` and `output` answer "what did the worker say?" and, for a row
        // with a configured extractor, they answer it with different bytes.
        // Measured against the built binary at `ba886c6`, one settled
        // `stream_json_result` dispatch: 48 bytes here against 258 there. Both
        // were honest about themselves and neither named the difference, so a
        // caller comparing them could not tell design from defect.
        //
        // ONE VOCABULARY, deliberately. A second dialect would be two surfaces
        // able to disagree about the words for their own disagreement, which is
        // the defect wearing a hat — the same reason the liveness block borrows
        // the monitor's words rather than inventing its own.
        //
        // Stated ALWAYS rather than only when an extractor ran. A line that
        // appeared only on the interesting case would make its absence the
        // claim, and absence is the one thing a reader cannot trust: nothing
        // renders it, so anybody else's bytes can supply it.
        if let output {
            lines.append(.field("served",
                                .exact(output.extractedBy.map {
                                    "extracted_answer (\($0.rawValue))"
                                } ?? "transcript")))
        }
        // Usage immediately after output, and only when an observation was
        // recorded. `nil` renders no usage lines at all so a pre-feature record
        // stays byte-identical; an observed `not_reported` still speaks.
        if let usage {
            lines += usage.renderedEntries
        }
        lines += teardownLines
        lines += continuationLines

        // WHAT COWORK ESTABLISHED ABOUT THE OUTPUT, STATED BEFORE ANY OF IT IS
        // SHOWN — and above the standing block for the same reason it is above
        // the two channel fences below. See the rule stated at the block itself.
        if let output {
            // Loss before content, so a reader cannot take the tail for the
            // whole answer without having been told (ADR 020 clause 5).
            if !output.isComplete {
                lines.append(.field("output-dropped-bytes",
                                    .count(output.standardOutput.droppedBytes
                                           + output.standardError.droppedBytes)))
            }
            if !output.standardOutput.isValidText || !output.standardError.isValidText {
                lines.append(.field("output-not-text",
                                    .exact("characters were replaced to render this")))
            }
            // What was TAKEN OUT, beside what was dropped and what was mangled,
            // and before the bytes themselves for the same reason as both:
            // evidence cowork altered must be known to be altered before it is
            // read (ADR 006 clause 7, ADR 020 clause 5).
            //
            // **Said only when it happened.** A line on every dispatch that
            // declares a credential would be a claim about evidence derived
            // from configuration rather than from a replacement cowork made,
            // and a claimed redaction that never happened is ADR 001 clause 7's
            // fault pointing the other way. Both channels together, because the
            // fact is about this dispatch's retained output.
            let redactions = output.standardOutput.redactions + output.standardError.redactions
            if redactions > 0 {
                lines.append(.field("output-redactions", .count(redactions)))
            }
        }
        // THE RULE EVERYTHING BELOW OBEYS, AND IT ADMITS EXACTLY ONE EXCEPTION.
        //
        //   1. Every field cowork states sits ABOVE every block a caller
        //      supplied, and no cowork key may be rendered between them.
        //   2. Every block COWORK authored the banner of sits above every block
        //      a caller supplied, for the same reason and by the same argument.
        //   3. The one deliberate exception is the liveness block, which is last
        //      on purpose and behind a fence of its own — its reason is written
        //      out where it is rendered, below.
        //
        // Nothing closes a caller block. `--- standing ---` opens the caller's
        // verbatim multi-line prose and there is no banner that ends it, so a
        // `key: value` line rendered afterwards is a line the caller could have
        // written first. Every reader in this repository takes the FIRST
        // statement of a key, which means a cowork key placed below here is not
        // merely hard to find — it is the caller's to state. That is why
        // `output-dropped-bytes`, `output-not-text` and `output-redactions` are
        // rendered above rather than beside the bytes they describe: they were
        // once below, and the caller's prose could state all three.
        //
        // CLAUSE 2 IS THE ONE THAT COST A SECOND ROUND. Moving those three
        // fields above the prose defended cowork's FIELDS and left cowork's
        // TRANSCRIPT BANNER undefended, which is the more valuable thing to
        // forge: a field is one number, and the banner is every byte a reader
        // takes for the worker's answer. Measured against the built binary at
        // `ba886c6`, with standing prose carrying the line `--- stdout ---`, a
        // reply held TWO `--- stdout ---` banners — the caller's first, cowork's
        // second — and `spokenOnStdout` returned the caller's own prose as the
        // worker's output. Nothing in the reply looked wrong while it did.
        //
        // The two channel blocks were SANDWICHED, which is why neither of the
        // rules that protect the other fences could reach them: a caller's block
        // above them ruled out first-wins, and a caller's task below ruled out
        // last-wins. Rendering the transcript ABOVE the standing block
        // un-sandwiches it. Cowork's `--- stdout ---` is now the first banner in
        // a settled reply with nothing of anybody else's above it, so first-wins
        // is as safe for the transcript as last-wins already is for liveness.
        //
        // Escaping the caller's banner-shaped lines was the alternative and it is
        // refused: ADR 025 clause 10 retains the prose so a later reader can see
        // the constraints the work was done under, and prose cowork rewrote is
        // not that. `StandingProseCannotForgeCoworksOwnFieldsJourney` asserts the
        // prose returns byte for byte for exactly this reason.
        //
        // A block or a key added here later goes ABOVE the standing block. There
        // is no test that can catch one going below, because the failure looks
        // exactly like a reply the caller happened to write.
        if let output {
            // Labelled and kept apart, because which channel said a thing is
            // part of what it means (ADR 020 clause 2).
            if !output.standardOutput.text.isEmpty {
                lines.append(.fenced("stdout", output.standardOutput.text))
            }
            if !output.standardError.text.isEmpty {
                lines.append(.fenced("stderr", output.standardError.text))
            }
        }
        // The prose itself, retained with the dispatch (ADR 025 clause 10) so a
        // later reader can see what constraints the work was done under.
        //
        // In a labelled block like the two channels above, and for the same
        // reason: it is somebody else's multi-line text, and folded onto a
        // `key: value` line it would be a value that can forge fields.
        //
        // BELOW THE TRANSCRIPT, which costs a human reader something and is paid
        // deliberately. The rules are reference material and the transcript is
        // the answer, so a reader scrolling for the answer now finds it first —
        // but that is a consolation rather than the reason. The reason is that
        // these are the only caller-supplied bytes that could precede cowork's
        // own banner, and there is no ordering in which they both precede the
        // transcript and cannot forge it.
        //
        // MEASURED, moving this block back up between the two channels: the
        // journey's stderr arm reddens and its stdout arm stays green, so each
        // channel is guarded on its own rather than both riding on one assertion.
        if let standing {
            lines.append(.fenced("standing", standing.prose))
        }
        // WHAT THE MIRROR PUBLISHED, AND NOT ONE WORD MORE.
        //
        // Present only for a dispatch that has not ended — `Status.of` reads the
        // state first and hands no liveness at all for a terminal one, because
        // `Registry.swift:1117` deletes `live/` at settlement and the window
        // between a terminal state appearing and the directory going is mean
        // 37.5ms, with 11 of 12 measured rounds catching a PARTIALLY deleted
        // `live/`. A reader there would report "no output yet" about a dispatch
        // that wrote 500 bytes and succeeded.
        //
        // The vocabulary is the MONITOR's, word for word (`LiveMirror.swift:485`
        // and `:492`), and deliberately not a second dialect: a user reading a
        // status and a user watching a monitor must not end up disagreeing about
        // the same dispatch.
        //
        // Notice what is absent. There is no "elapsed since dispatch" and no
        // "how long it has held this state" — `record.json` has 22 top-level
        // keys and not one of them is temporal, so both would be cowork stating
        // what it never established. And there is no arrival clock: see
        // `MirrorLiveness` for the three mechanisms that refuted it.
        //
        // DOWN HERE, BELOW EVERY OTHER BLOCK, AND BEHIND A FENCE OF ITS OWN —
        // and that is the whole of what separates this from the rest of the
        // reply. `mirror-published-ago` is a LIVE CLOCK: it is
        // `now − mtime(<channel>.account)` computed at render time
        // (`MirrorLiveness.swift:170`), so two reads of one running dispatch
        // that nothing else touched differ once more than TWENTY MILLISECONDS
        // separates them. Measured, that silently broke a whole-reply byte
        // equality assertion about one run in five, and a defect that reads as
        // flakiness is the class that survives review. Every other line above is
        // a fact about the dispatch; these vary with the reading. A reader that
        // wants "did anything change?" compares the region above the fence.
        //
        // A BOUNDARY rather than a filter over key names, because a filter
        // naming today's three lines is correct exactly until a fourth joins
        // them and then rots in silence. What is excluded is a REGION, and this
        // function decides what goes in it.
        //
        // AND THE POSITION IS WHAT MAKES THE BOUNDARY SAFE TO TRUST. A fence
        // above `--- standing ---` or the two channels would leave somebody
        // else's verbatim bytes below it, so a caller writing the literal line
        // `--- liveness ---` into its standing prose could put arbitrary text
        // outside the compared region — or be mistaken for cowork's own block
        // outright. Cowork's fence is authoritative ONLY because it is LAST.
        //
        // Nothing is lost by sitting under the transcript, because there is
        // never a transcript to sit under: liveness is rendered only for a
        // dispatch that has NOT ended, and `output` is settled at the ending, so
        // the two are mutually exclusive by construction. Standing prose is
        // frozen at dispatch and cannot move afterwards. The region above the
        // fence is therefore genuinely invariant rather than invariant by
        // convention.
        //
        // NO BLOCK, NO FENCE. A fence with nothing under it would be cowork
        // announcing a region it has nothing to put in, and the simpler rule is
        // the one a reader can act on: a reply with no fence has no clock in it
        // and every byte of it is comparable.
        //
        // A REGION rather than three more fields, in the structure as well as on
        // the wire, and for the same reason: a reader that wants "did anything
        // change?" compares everything outside it. In an object the boundary is
        // a key, so the same comparison is a key nobody has to parse for.
        if let liveness {
            lines.append(.region("liveness", banner: "liveness", Answer([
                .field("worker-output", .exact(liveness.isSilent
                    ? "no output yet: nothing written on either channel"
                    : "stdout \(liveness.stdoutBytesRead) B "
                        + "stderr \(liveness.stderrBytesRead) B")),
                .field("mirror-published-ago",
                       .exact("\(Self.seconds(liveness.publishedAgo))s")),
                // A FROZEN BEAT WINS and nothing is said about the worker. The
                // account is the only evidence there is, and a mirror that has
                // stopped publishing is reporting nothing about anybody —
                // calling a wedged flusher a silent worker is the exact
                // confusion this vocabulary exists to end.
                .field("mirror", .exact(liveness.isStale
                    ? "stale: the mirror account did not advance; "
                        + "nothing is known about the worker"
                    : "live")),
            ])))
        }
        // THE EXACT TASK, GENUINELY LAST — after every field cowork writes and
        // after the worker's own channels, and only when a caller asked for it
        // by name.
        //
        // Last is what makes it safe, and it is the same rule `mintedRole`
        // (`main.swift:1143`) already ships on the same fenced grammar. These are
        // somebody else's bytes rendered byte for byte: a task carrying a newline
        // can write anything that looks like a field, so there must be nothing
        // below it for one to forge. Under the fence there is nothing below it.
        //
        // The head and its counts are STILL rendered above. The argument adds the
        // exact text; it does not take the counts away, or a caller would have to
        // make two calls to learn both.
        if includingExactTask {
            lines.append(.fenced("task", task))
        }
        return Answer(lines)
    }

    /// WHAT A STATUS REPLY LOOKS LIKE AS DATA — declared here, beside the
    /// function that renders it.
    ///
    /// **`required` is thirteen keys out of seventy, and that is honest rather
    /// than lazy.** Almost everything cowork reports about a dispatch is
    /// conditional: no verdict while it runs, no `origin-*` on a record written
    /// before origins existed, no transcript until the capture settles, no
    /// liveness once it has ended. A schema promising any of those would teach a
    /// client to read a key that will not be there.
    ///
    /// Shared by `dispatch_status`, `dispatch_wait`, `dispatch_cancel` and
    /// `dispatch_finish`, because they share the renderer. A second list for the
    /// other three would be three more places to forget a field.
    static var schema: AnswerSchema {
        AnswerSchema([
            // The control region.
            .init("next", .string),
            .init("monitor", .string),
            .init("monitor-bound", .string),
            .init("id", .string, required: true),
            .init("next-for", .string, required: true),
            .init("state", .string, required: true),
            .init("backend", .string, required: true),
            // REQUIRED, because it is answered on every dispatch — see
            // `attachment`, and the reason its absence would be the more
            // misleading answer.
            .init("workers", .string, required: true),
            .init("model", .string),
            .init("effort", .string),
            .init("configuration-snapshot-revision", .string),
        ]
        + DispatchOrigin.schemaProperties
        + WorkerStart.schemaProperties
        + [
            .init("role", .string),
            .init("role-origin", .string),
            .init("role-digest", .string),
            .init("workspace", .string, required: true),
            .init("workspace-semantics", .string),
            .init("wait-expired-after", .string),
            .init("waits-expired", .number),
            .init("awaiting-input", .string),
            // THE CHILD'S OWN VOICE. Every one is conditional, and the two
            // shapes are deliberate: `worker-message` is a LIST because a
            // JSON object cannot hold one key twice and a caller reading the
            // third message must not have to count lines for it, while a
            // question is at most one because `ask_parent` does not return
            // until it is answered.
            .init("worker-said", .number),
            .init("worker-said-elided", .number),
            .init("worker-message", .strings),
            .init("worker-question", .string),
            .init("worker-question-id", .number),
            .init("worker-question-answer-with", .string),
            // The worker's own account of stopping, under the key its ending
            // names. Two keys and never both.
            .init("needs-input", .string),
            .init("blocked", .string),
            .init("intent-display", .string, required: true),
            .init("task-display", .string, required: true),
            .init("task-characters", .number, required: true),
            .init("task-elided-characters", .number, required: true),
            .init("task-bound-by", .string, required: true),
            .init("task-info", .string, required: true),
            .init("session-driver", .string),
            .init("session-driver-version", .string),
            .init("session-driver-fingerprint", .string),
            .init("current-turn", .number),
            .init("last-successful-turn", .number),
            .init("input-transfer", .string),
            .init("awaiting-reply-to-turn", .number),
            .init("verdict", .string),
            .init("timeout-limit", .string),
            .init("timeout-phase", .string),
            .init("cancellation-cause", .string),
            .init("diagnostic", .strings),
            // What the worker reported producing, declared beside the verdict it
            // reported it with. The property itself is built in `produced`'s own
            // block above, so the keys are named in exactly one place.
            producedSchema,
            .init("standing.requested", .number),
            .init("standing.written", .string),
            .init("standing.offered", .string),
            .init("standing.load", .string),
            .init("standing.cleanup", .string),
            .init("endpoint.standing-in-request", .boolean),
            .init("containment", .string, required: true),
            .init("output", .string, required: true),
            .init("served", .string),
        ]
        + UsageEvidence.schemaProperties
        + [
            .init("teardown", .string),
            // An ARRAY even when one word was stated: `teardown-hook` is said
            // at two places the text keeps apart.
            .init("teardown-hook", .strings),
            .init("teardown-hook-exit", .number),
            .init("teardown-hook-diagnostics", .string),
            .init("teardown-reclaim", .string),
            .init("teardown-held-by", .string),
            .init("attempt-of", .string),
            .init("predecessor-fingerprint", .string),
            .init("current-fingerprint", .string),
            .init("continuation-handle-sent", .string),
            .init("continuation-handle-returned", .string),
            .init("continuation", .string),
            .init("continuation-handle", .string),
            .init("continuation-witness", .string),
            .init("output-dropped-bytes", .number),
            .init("output-not-text", .string),
            .init("output-redactions", .number),
            // The fenced regions: somebody else's bytes, whole.
            .init("stdout", .string),
            .init("stderr", .string),
            .init("standing", .string),
            .init("task", .string),
            .init("liveness", .object(AnswerSchema([
                .init("worker-output", .string, required: true),
                .init("mirror-published-ago", .string, required: true),
                .init("mirror", .string, required: true),
            ]))),
        ])
    }

    /// One duration, to a tenth of a second, in the one spelling this surface
    /// uses. Built by hand rather than through a formatter because a locale that
    /// writes `0,0` would hand a caller a value it cannot parse back.
    private static func seconds(_ interval: Double) -> String {
        let tenths = Int((interval * 10).rounded())
        return "\(tenths / 10).\(tenths % 10)"
    }

    /// What a caller is told about teardown: the stored FACT when something
    /// happened, or the HOLD derived at read time when nothing did. The two
    /// are mutually exclusive by construction — held is derived from the
    /// absence of a fact — and every line is conditional on the dispatch
    /// having DECLARED a teardown, so an ordinary record renders
    /// byte-identical to a build that never heard of one.
//: @use-case:dispatch.workspace.teardown_after_a_run_waits_for_containment_and_says_so
    private var teardownLines: [Answer.Entry] {
        guard let teardown else { return [] }
        if let fact = teardownFact {
            // Stage zero on its own: the run began and neither stage has
            // reported. Which of the two things that means is not derivable
            // from the fact alone, and it is derivable from the record — a
            // teardown this run began is one this run is still performing,
            // because the fact would carry an outcome otherwise, and one begun
            // by a run that is not this one will never be taken up here. There
            // is NO resume, so the second is said rather than the gap left for
            // a caller to read as a teardown that never happened.
            if fact.hook == nil, fact.reclaim == nil {
                return [.field("teardown",
                               .exact(ownedByTheReadingRun ? "running"
                                                           : "started-not-resumed"))]
            }
            // The two stages as their own lines, never folded: how the hook
            // exited explains nothing about the reclaim, and neither explains
            // the worker's outcome (ADR 027 clause 8).
            var lines: [Answer.Entry] = []
            if let hook = fact.hook {
                // The fault FIRST, and it is the whole of what stage one has to
                // say: a hook that never started or that something else killed
                // produced no exit and is not the deadline's, and a stage that
                // renders nothing is read as one that ran (ADR 027 clause 8).
                // `teardown-hook` is stated more than once — a fault here, the
                // deadline two lines below with the exit status between them —
                // so it collects into one array rather than a key a JSON object
                // could not hold twice.
                switch hook.fault {
                case .notStarted:
                    lines.append(.recurring("teardown-hook", .exact("not-started")))
                case .signalled:
                    lines.append(.recurring("teardown-hook", .exact("signalled")))
                case .none: break
                }
                if let exit = hook.exit {
                    lines.append(.field("teardown-hook-exit", .count(Int(exit))))
                }
                if hook.deadlineExpired {
                    lines.append(.recurring("teardown-hook", .exact("deadline-expired")))
                }
                // What the hook SAID, wherever the stage did not end cleanly.
                // The bytes were captured, bounded and made durable and nothing
                // rendered them, which handed a caller a number and left them
                // to guess at the reason. A hook that did its job and said so
                // is not reporting a problem, so its chatter stays out.
                //
                // FOLDED, on the declared-reason grammar: it is somebody else's
                // multi-line text, and unfolded on a `key: value` line it would
                // be a value that can forge a field of cowork's.
                if !hook.diagnostics.isEmpty, hook.fault != nil || hook.deadlineExpired
                    || hook.exit != 0 {
                    lines.append(.field("teardown-hook-diagnostics",
                                        .folded(hook.diagnostics)))
                }
            }
            if let reclaim = fact.reclaim {
                lines.append(.field("teardown-reclaim", .exact(reclaim.rawValue)))
            }
            return lines
        }
        // No fact. Only a provisioned, declared, TERMINAL record has a
        // decision to account for; a live one is simply not there yet.
        guard provisioned, state.isTerminal else { return [] }
        if !teardown.endings.contains(state) {
            // The recorded set is on the record, so the hold is derivable.
            return [.field("teardown-held-by", .exact("ending_not_in_set"))]
        }
        switch containment {
        case .fault: return [.field("teardown-held-by", .exact("containment_fault"))]
        case .unchecked: return [.field("teardown-held-by", .exact("containment_unchecked"))]
        case .pending, .clean:
            // The gates released and nothing ran: the crash window, made
            // visible. There is NO resume — a follow-up may legitimately
            // occupy the directory after a restart, and a caller argv is not
            // idempotent — so the decision is said rather than the gap
            // hidden: decided, not run, and it will not be run.
            // (`evidence_pending` is folded out here on the plan's ruling —
            // near-unobservable, and not worth a vocabulary word.)
            return [.field("teardown", .exact("decided-not-run"))]
        }
    }
//: @use-case:end dispatch.workspace.teardown_after_a_run_waits_for_containment_and_says_so

    /// Everything this dispatch has to say about continuing, in the order a
    /// reader meets it: what it was built from, what was approved to build it,
    /// what came back, what that established, and what it left behind.
    ///
    /// **The pointer and the verdict are different fields and only the second
    /// ever carries a claim.** `attempt-of` is written the moment a follow-up is
    /// admitted, long before anything is witnessed, so it never says
    /// `continued` — and nothing here derives one from the other. A reader that
    /// wants to say a conversation carried on has to look at the thing that was
    /// actually established.
    ///
    /// Every line is DERIVED, none is stored: the handle is read out of the
    /// transcript that already settled, and the verdict from comparing it with
    /// what was sent. A record that could be amended after its ending to say it
    /// continued would be an ending revised by evidence (ADR 018 clause 5).
    private var continuationLines: [Answer.Entry] {
        guard let continuation else { return [] }
        var lines: [Answer.Entry] = []
        // The handle that came back to THIS dispatch, whoever it was for.
        //
        // Read here and rendered NOWHERE. A handle is a capability — whoever
        // holds the bytes can resume that conversation against the user's own
        // agent — and ADR 003 clause 8 and ADR 016 clause 2 both say it is
        // never returned by `status` or `output`. It is used to derive the
        // presence words and the verdict below, and cowork keeps the bytes for
        // the launch `follow_up` builds from them.
        let returned = ContinuationHandle.read(continuation.field,
                                               stored: continuationHandle, from: output)

        if let attempt = continuation.attempt {
            // `.exact`, exactly as it shipped: these are values cowork minted or
            // derived, and this refactor changes no byte of any reply. Widening
            // the escaping here would be a separate fix, and a separate fix
            // smuggled into a refactor is one nobody reviewed.
            lines.append(.field("attempt-of", .exact(attempt.predecessor)))
            // The whole acknowledgement, so a later reader sees WHICH transition
            // was approved rather than merely that something was.
            if let acknowledged = attempt.acknowledged {
                lines.append(.field("predecessor-fingerprint",
                                    .exact(acknowledged.predecessorFingerprint)))
                lines.append(.field("current-fingerprint",
                                    .exact(acknowledged.currentFingerprint)))
            }
            // That a handle went out, and never which one. An attempt exists
            // exactly when cowork sent the predecessor's handle back, so the
            // fact is `present` whenever this line is stated at all — and it is
            // stated only on a follow-up, because a dispatch that continued
            // nothing sent nothing.
            lines.append(.field("continuation-handle-sent",
                                .exact(HandlePresence.present)))
            // "A handle came back" and "no handle came back at all" are
            // different facts and a caller acts differently on them, so the
            // absence is SAID rather than left out. WHICH handle came back is
            // answered by the verdict on the next line — `present` beside
            // `continued` is the one that went out, `present` beside
            // `unwitnessed` is a different one — so every distinction the bytes
            // carried survives without the bytes.
            lines.append(.field("continuation-handle-returned",
                                .exact(HandlePresence.of(returned))))
            if let verdict = continuation.verdict(handleReturned: returned) {
                lines.append(.field("continuation", .exact(verdict.rawValue)))
            }
        }
        // What this dispatch itself issued, for a successor to use — and whether
        // that handle may ever be witnessed. Beside each other because the
        // second is about the first: a run that issued nothing has neither, and
        // a witness marker over an absent handle would describe nothing.
        //
        // The ABSENCE of the line is how "none was issued" is said here, rather
        // than a word claiming a handle exists. A dispatch to a row that
        // declares no continuation mechanism reaches none of this at all — the
        // guard above returns — so `absent` is never said about a run that
        // could never have continued.
        if returned != nil {
            lines.append(.field("continuation-handle", .exact(HandlePresence.present)))
            lines.append(.field("continuation-witness",
                                .exact(continuation.witness.rawValue)))
        }
        return lines
    }

    /// The two words the three handle keys may carry, and no third.
    ///
    /// One vocabulary across all three, deliberately: a reader branching on
    /// `present` should not have to know that its opposite is spelt differently
    /// on a neighbouring line. `absent` rather than the `none` this file used
    /// to write for exactly that reason.
    private enum HandlePresence {
        static let present = "present"
        static let absent = "absent"

        /// A handle stated as the fact a caller acts on, and never as bytes.
        static func of(_ handle: String?) -> String {
            handle == nil ? absent : present
        }
    }
}

// MARK: The next call

public extension DispatchStatus {
    /// What a `wait` established by holding until its own limit ran out.
    ///
    /// Only `wait` can construct one, and only when its ceiling is what released
    /// it: a wait the ending released learned nothing about waiting, and a wait
    /// the session guard released learned that the worker wants a caller, not
    /// that it outlasted anything.
    struct WaitExpiry: Equatable, Sendable {
        /// The limit that elapsed, whole, without the dispatch settling.
        public let limit: Duration
        /// How many waits on this dispatch have now run to their ceiling,
        /// counting this one. One is a hope confirmed once; the second is the
        /// fact that this worker is outlasting the calls asking about it.
        public let count: Int

        public init(limit: Duration, count: Int) {
            self.limit = limit
            self.count = count
        }
    }

    /// The one call that advances what a caller knows about THIS dispatch, as
    /// the single-line JSON object line one carries — or `nil` when cowork has
    /// established that no call would.
    ///
    /// **It answers one question and never a second.** Not "what should you do
    /// next", and never "before anything else": an orchestrator that dispatched
    /// A and obeyed a mandatory `wait A` before dispatching B would have its
    /// fan-out destroyed by a helpful line. It is authoritative if the caller
    /// chooses to go on observing this dispatch, and a caller that abandons one
    /// has disobeyed nothing.
    ///
    /// **Every arm is derived from something cowork established.** The live arm
    /// from the state, because a worker that may still move is moved by nothing
    /// else. The ending arm from the OUTPUT — never from `isTerminal`, which
    /// says the worker is gone and says nothing whatever about whether the
    /// caller is holding what it said. Today every non-trivial ending is partial
    /// because the inline transcript is silently cut to a tail; when that is
    /// fixed this rule changes nothing and simply stops naming a call nobody
    /// needs, which is what deriving it from a fact rather than from a state
    /// buys.
    var nextCall: String? {
        guard state.isTerminal else {
            // Live, and still nothing to call: `reply` needs a message only the
            // caller can supply and an `expected_turn_id` it refuses without, so
            // a directive here would be an instruction no agent could carry out.
            // The requirement is stated instead, as its own line.
            guard state != .awaitingInput else { return nil }
            // AND THE SAME FOR A WORKER STOPPED ON A QUESTION, which is the
            // whole of the deadlock fix. The state is still `running` — the
            // worker exists and holds its context — so every rule above would
            // hand this caller `dispatch_wait`, and it would be cowork telling a
            // parent to sleep on a child that is waiting for that parent.
            // Neither would ever move.
            //
            // It names no call for the identical reason `awaiting_input` names
            // none: the answer is a message only the caller can compose. The
            // requirement is stated instead, and it carries the question's
            // number so the caller has everything but the words.
            guard askedOfTheCaller == nil else { return nil }
            return Self.call(CoworkTool.wait.name, ["id": id.value])
        }
        guard let remaining = unfetchedSource else { return nil }
        return Self.call(CoworkTool.output.name, ["id": id.value, "source": remaining])
    }

    /// Which channel still has bytes the caller is not holding, or `nil` when
    /// cowork established that the transcript is whole.
    ///
    /// Read off the SAME fact `output-dropped-bytes` is rendered from, so the
    /// directive and the evidence for it can never disagree — a caller can see
    /// why it was sent.
    private var unfetchedSource: String? {
        guard let output, !output.isComplete else { return nil }
        // stdout when stdout lost bytes, stderr when only stderr did. Naming the
        // channel that dropped nothing would send a caller to a page that holds
        // exactly what they already have.
        if !output.standardOutput.isComplete { return "stdout" }
        if !output.standardError.isComplete { return "stderr" }
        return nil
    }

    /// The worker's own account of why it stopped, under the key its ending
    /// names — or `nil` for an ending no worker declared.
    ///
    /// Reported and never interpreted. "Is there more to read" and "why did it
    /// stop" are orthogonal questions that were once tangled: the first is the
    /// completeness fact above and applies to all six endings, the second is
    /// this and applies to these two. Neither displaces the other.
    fileprivate var declaredStop: (key: String, reason: String)? {
        guard let verdict, verdict.strength == .declared else { return nil }
        let key: String
        switch state {
        case .needsInput: key = "needs-input"
        case .blocked: key = "blocked"
        default: return nil
        }
        guard let reason = verdict.diagnostics
            .first(where: { $0.hasPrefix("reason=") })?
            .dropFirst("reason=".count) else { return nil }
        return (key, String(reason))
    }

    /// One call, ready to make, in the one canonical serialisation.
    ///
    /// A single-line JSON object because `next: <tool> key=value` is not a
    /// grammar: it has no answer for a value containing a space, an `=`, a quote
    /// or a newline, and the ellipsis the first draft wrote in place of the
    /// missing arguments was the missing operand admitting itself.
    ///
    /// Built by hand rather than through `JSONSerialization` because the ORDER
    /// is part of what is being promised — a caller reads `tool` first — and the
    /// serialiser sorts or shuffles keys as it pleases.
    ///
    /// Internal rather than private for exactly one caller outside this file:
    /// the argv monitor's terminal block, which names the call that reads the
    /// output back. Shared rather than copied because the grammar is a promise
    /// — `tool` first, every required argument present, one serialisation — and
    /// a second implementation of a promise is how two surfaces start telling
    /// callers subtly different things.
    static func call(_ tool: String, _ arguments: KeyValuePairs<String, String>) -> String {
        let named = arguments
            .map { #""\#(quoted($0.key))":"\#(quoted($0.value))""# }
            .joined(separator: ",")
        return #"{"tool":"\#(quoted(tool))","arguments":{\#(named)}}"#
    }

    /// One JSON string's contents. Every identifier cowork mints is safe raw;
    /// escaping anyway is what keeps that a property of the encoder rather than
    /// of the minting rule it happens to sit next to.
    private static func quoted(_ text: String) -> String {
        var escaped = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": escaped += #"\""#
            case "\\": escaped += #"\\"#
            case "\n": escaped += #"\n"#
            case "\r": escaped += #"\r"#
            case "\t": escaped += #"\t"#
            case let other where other.value < 0x20:
                let digits = String(other.value, radix: 16, uppercase: true)
                escaped += #"\u"# + String(repeating: "0", count: 4 - digits.count) + digits
            case let other: escaped.unicodeScalars.append(other)
            }
        }
        return escaped
    }

    /// Somebody else's sentence, on ONE line, so it stays a value.
    ///
    /// Narrow on purpose: it is the newline that turns a value into a field, and
    /// the field it most easily forges is `--- stdout ---`, which does not lie to
    /// a reader — it BLINDS one, because every reader here stops at the first
    /// banner and a hidden field is indistinguishable from one cowork chose not
    /// to write. Ordinary prose passes through byte-identical, so what a caller
    /// reads back is what the worker declared.
    ///
    /// The grammar itself now lives on `Answer.Scalar.folded`, where the two
    /// views of one value are decided together: the text is folded, and the
    /// structure carries the sentence whole, because a structured member cannot
    /// become a field and has nothing to be defended from.
    fileprivate static func oneLine(_ text: String) -> String {
        Answer.Scalar.folding(text)
    }
}

/// Reading a dispatch back. Read-only by construction: it holds a store and
/// asks it questions, and has no way to change anything (ADR 016 clause 7).
public struct Status: Sendable {
    /// The caller named something that does not exist. Distinct from a fault,
    /// which is cowork failing to answer a fair question.
    public enum Refused: Error, Equatable, Sendable {
        case noSuchDispatch(DispatchID)
    }

    private let records: DispatchRecords
    /// The epoch this run holds, when it holds one. Read-only still: it is
    /// used to compare against a record's owner and never written anywhere.
    /// `nil` for a reader with no run of its own, which reads every record as
    /// somebody else's — the truthful default for a tool that only looks.
    private let owner: Epoch?
    /// Whatever can look at a dispatch's live mirror, or nothing.
    ///
    /// OPTIONAL, on the same rule `owner` is: `DispatchRecords` is a protocol
    /// with no root — `rootDirectory` exists only on
    /// `FileSystemDispatchRecords` — so a reader built over an in-memory store
    /// has no mirror to read and must say nothing about one. `nil` renders no
    /// liveness block at all, which is what a reader that cannot look has to
    /// say; a default that guessed `no output yet` would be reporting on a
    /// worker nobody looked for.
    private let liveMirror: LiveMirrorReader?
    /// Whatever can look at a dispatch's worker journal, or nothing.
    ///
    /// OPTIONAL on exactly the same terms as `liveMirror`, and for the same
    /// reason: the journal lives under a records root, `DispatchRecords` is a
    /// protocol with no root, and a reader that cannot look must say nothing
    /// rather than report a worker that said nothing.
    private let workerJournal: WorkerJournalReader?

    public init(records: DispatchRecords, owner: Epoch? = nil,
                liveMirror: LiveMirrorReader? = nil,
                workerJournal: WorkerJournalReader? = nil) {
        self.records = records
        self.owner = owner
        self.liveMirror = liveMirror
        self.workerJournal = workerJournal
    }

    /// Reading back an identifier a caller was given.
    ///
    /// Takes the string rather than a `DispatchID`, because minting one stays
    /// cowork's alone (ADR 016 clause 3) — a caller hands back what it was
    /// told, and a value naming nothing is refused rather than trusted.
    public func of(_ value: String) throws -> DispatchStatus {
        try of(DispatchID(value: value))
    }

    public func of(_ id: DispatchID) throws -> DispatchStatus {
        guard let record = try records.record(id) else {
            throw Refused.noSuchDispatch(id)
        }
        return DispatchStatus(
            id: record.id,
            backend: record.backend,
            // What the caller said it was for, read off the record like
            // everything else here. Never derived: the one line in this reply
            // written for a person is also the one cowork must not write.
            intent: record.intent,
            task: record.task,
            // Off the RECORD, which is the only thing that can say. It was
            // frozen at this dispatch's birth from the three configuration
            // layers; asking the configuration again here would answer with
            // whatever the file says now, about a worker started under
            // something else.
            attachment: record.attachment,
            workspace: record.workspace,
            state: record.state,
            verdict: record.verdict,
            // Both read from the record. Both used to be answered around it —
            // containment from a constant, settlement from whether an output
            // happened to be there — which was defensible only while nothing
            // wrote either field. The guardian has recorded reap failures since,
            // so a worker that may have survived had its `fault` stop at the
            // store instead of reaching the one caller who could act on it; and
            // an ending settled with nothing to give was reported as one whose
            // transcript was still coming, which it never was.
            containment: DispatchStatus.Containment(record.containment),
            outputSettlement: DispatchStatus.OutputSettlement(record.settlement),
            output: record.output,
            session: record.session,
            standing: record.standing,
            continuation: record.continuation,
            continuationHandle: record.continuationHandle,
            usage: record.usage,
            // Off the ROUTE the record kept, never re-split out of the backend
            // name it sits inside — which is the whole reason the route is
            // stored, and the one thing that tells a model somebody named apart
            // from a row somebody named whole.
            model: record.route.model,
            effort: record.effort,
            // The same route, answering a different question: not which model
            // ran, but what the directory it was given actually bought.
            workspaceSemantics: WorkspaceSemantics.of(route: record.route,
                                                      workspace: record.workspace),
            provisioned: record.provisioned,
            teardown: record.teardown,
            teardownFact: record.teardownFact,
            ownedByTheReadingRun: owner != nil && record.owner == owner,
            // Off the record and never re-derived: the whole point of storing
            // it is that a reader holding nothing but the file can say what
            // authorised this dispatch after the file has changed.
            configurationSnapshotRevision: record.configurationSnapshotRevision,
            role: record.role,
            origin: record.origin,
            // What the worker reported producing, off the record and never
            // derived. The channel it was written through is removed when the
            // dispatch settles, so the record is the only thing that can say.
            deliverables: record.deliverables,
            // THE STATE IS READ FIRST, and a terminal record is not looked at.
            //
            // `Monitor` enforces the same rule, and since
            // `0b60571 refactor: the monitor's judgement leaves the loop so a
            // table can prove it` it enforces it through a DECISION TABLE rather
            // than a `!terminalSeen` guard: `LiveMirror.swift:432` reads the
            // mirror only under `decision == .watch(statingMirrorFacts: true)`
            // with an `observedState` in hand. So "is this dispatch still going"
            // is answered in one place there and the reading hangs off the
            // answer. The line here is the same judgement, made where a record
            // is read instead of where a loop is driven.
            //
            // `Registry.swift:1117` deletes `live/` at settlement, so anything
            // read there is a race with a deletion and never a fact about a
            // worker. Measured, the window is mean 37.5ms wide and 11 of 12
            // rounds saw a partially deleted `live/` — including both accounts
            // present with both data files already gone, which is exactly the
            // shape that reads as "no output yet" about a dispatch that wrote
            // 500 bytes and succeeded.
            liveness: record.state.isTerminal ? nil : liveMirror?.liveness(of: record.id),
            // READ WHETHER OR NOT THE DISPATCH HAS ENDED, which is the opposite
            // of the liveness rule above and not an inconsistency. The mirror
            // describes a worker that is running, so reading it after the ending
            // is a race with a deletion; the journal is what the worker SAID,
            // and that is the record of the run — a parent whose ordinary shape
            // is `dispatch → wait → status` reads every one of those messages
            // after the worker has gone, or it reads none of them at all.
            //
            // The question inside it is gated on the state instead, at
            // `askedOfTheCaller`, because a question is the one part that asks
            // the reader to act and a dead worker cannot be answered.
            //
            // The record's own token is what makes the words in the journal
            // this dispatch's rather than anybody's. It is here rather than
            // resolved inside the reader because this caller is already holding
            // the record that names both the journal and the secret.
            worker: workerJournal?.conversation(of: record.id,
                                                sealedWith: record.declarationToken),
            recordedWorker: record.worker)
    }
}

private extension DispatchStatus.Containment {
    /// Switched rather than carried across by raw value, so a case added to the
    /// record's vocabulary stops the build here and is decided about, instead of
    /// arriving at a caller as whatever this fell back to.
    init(_ recorded: CoworkKit.Containment) {
        switch recorded {
        case .pending: self = .pending
        case .unchecked: self = .unchecked
        case .clean: self = .clean
        case .fault: self = .fault
        }
    }
}

private extension DispatchStatus.OutputSettlement {
    /// See the note on `DispatchStatus.Containment`'s. A settlement that could
    /// not be written becomes `fault` rather than anything a caller might wait
    /// on, because waiting is the one thing that never ends there.
    init(_ recorded: Settlement) {
        switch recorded {
        case .pending: self = .pending
        case .complete: self = .complete
        case .persistenceUncertain: self = .persistenceUncertain
        case .persistenceFault: self = .fault
        }
    }
}

// MARK: - What the worker said, and what it is waiting to be told

/// THE CHILD'S OWN VOICE, in one block, kept apart from everything above it.
///
/// It is a separate extension rather than fifty more lines inside `answer(...)`
/// because it is a separate question: every other field there is something
/// cowork established ABOUT a dispatch, and these are the dispatch's worker
/// speaking for itself. A reader deciding whether to trust a line needs to know
/// which of those it is looking at without tracing the value back.
///
/// **Every worker-supplied value here is `escaped` and none is `folded`.** A
/// message is bytes a worker wrote, and this block renders ABOVE the transcript
/// banners — the place `Status`'s own fence rule says nothing a caller supplied
/// may ever be rendered. Escaping is what makes that safe rather than an
/// exception to it: a newline arrives as a visible `\u{A}` and cannot open a
/// line, so a worker writing `--- stdout ---` or `next: …` into a message
/// produces a value, never a field and never a banner.
public extension DispatchStatus {
    /// The question this dispatch's worker is stopped on and waiting for THIS
    /// caller to answer, or `nil`.
    ///
    /// **Gated on the dispatch still being live, and that is not belt and
    /// braces.** The journal outlives the run, so a dispatch that ended while a
    /// question was outstanding still has one in its journal for ever. Reporting
    /// it would send a caller to unblock a process that exited — and, worse,
    /// would take `next:` away from an ending that has a transcript to fetch.
    var askedOfTheCaller: WorkerQuestion? {
        guard !state.isTerminal else { return nil }
        return worker?.pending
    }

    /// The block, or nothing at all.
    var workerLines: [Answer.Entry] {
        guard let worker, !worker.isSilent else { return [] }
        var lines: [Answer.Entry] = []
        if worker.said > 0 {
            // The TOTAL first, because it is the fact a reader checks its own
            // view against. Stated even when nothing was left out, so a caller
            // whose view is complete is TOLD so rather than left to infer it
            // from an absent line.
            lines.append(.field("worker-said", .count(worker.said)))
            lines.append(.field("worker-said-elided", .count(worker.elided)))
            // ONE ENTRY PER MESSAGE, repeated rather than joined, for the reason
            // `diagnostic` is: they are separate statements and joining them
            // loses where one ends and the next begins. A JSON object cannot
            // hold one key twice, so the structured view gets an array.
            lines.append(.repeated("worker-message", worker.recent.map {
                .escaped("\($0.level.rawValue): \($0.text)")
            }))
        }
        guard let asked = askedOfTheCaller else { return lines }
        // The question LAST of the three, because it is the one that asks the
        // reader to do something, and a reader that stops here has still read
        // it.
        lines.append(.field("worker-question", .escaped(asked.text)))
        // The number an answer must name. There is no absent, zero, wildcard or
        // latest question — the same ruling `awaiting-reply-to-turn` makes, for
        // the same reason: a delayed answer naming none would settle a question
        // this caller never saw.
        lines.append(.field("worker-question-id", .count(asked.number)))
        // A REQUIREMENT, not a call, in the voice `awaiting-input` already uses.
        // Cowork holds the identifier and the number and cannot hold the words,
        // so composing a `next:` here would be an instruction no agent could
        // carry out — and a half-composed one would be worse, because a model
        // would send it.
        lines.append(.field("worker-question-answer-with",
                            .exact("\(CoworkTool.reply.name), naming answers_question "
                                   + "\(asked.number) — the message is the caller's to give, "
                                   + "and cowork has no basis to compose one. Until it is "
                                   + "answered this worker is stopped, so waiting advances "
                                   + "nothing")))
        return lines
    }
}
