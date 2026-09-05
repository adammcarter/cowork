import Foundation

/// The meaning of `dispatch`: start one dispatch against the explicitly named
/// visible backend, or say honestly why not (ADR 016).
public struct Dispatcher: Sendable {
    /// This server instance's cooperative attribution, derived once at the
    /// composition root and reused by every dispatch.
    public let lineage: Lineage

    /// A dispatch that did not happen is either refused or faulted, and the
    /// difference matters: a refusal is the caller's to correct, a fault is
    /// cowork failing at its own job. Neither is ever an acknowledgement.
    public enum Failure: Error, Equatable, Sendable {

        /// The call was wrong, and nothing was attempted.
        public enum Refusal: Equatable, Sendable {
            case emptyTask
            /// An intent that names nothing. Separate from `emptyTask` because
            /// the fix is different: a caller who sent a blank task has no work
            /// to do, and one who sent a blank intent has work nobody watching
            /// can recognise.
            case emptyIntent
            /// An intent longer than a person reads at a glance. The ceiling is
            /// small on purpose — this is a label, and a caller who pastes a
            /// brief into it has mistaken it for the task.
            case oversizedIntent(bytes: Int, ceiling: Int)
            case noSuchBackend(named: String, configured: [String])
            /// Configured globally, hidden from this project by its profile
            /// selection. Named separately from `noSuchBackend` because they
            /// have different fixes: one is a typo, the other is a decision
            /// somebody made about this project.
            case maskedBackend(named: String, visible: [String])
            /// In the user's own configuration, and this build cannot run it.
            /// Never reported as absent — cowork does not deny things the user
            /// can see in their own file.
            case backendNotRunnable(named: String, because: String)
            case unusableConfiguration(String)
            case unrepresentableArgument
            case unusableWorkspace(because: String)
            /// Asked for a conversation against a row that selects no session
            /// driver. Refused BY NAME, which is what ADR 016 clause 4 requires
            /// of any unsupported operation: the alternative is the silent
            /// degradation where a caller asks for a conversation, is handed an
            /// ordinary one-shot dispatch and an identifier, and never learns
            /// the difference.
            case interactiveNotSupported(named: String)
            /// Asked to detach a worker whose row hands it a credential cowork
            /// itself resolved.
            ///
            /// **Refused rather than quietly detached, because the alternative
            /// is a secret on the disk.** ADR 006 clause 7's replacement happens
            /// on the way INTO the capture ring — the ring's own words are that
            /// nothing unredacted is ever written into its storage — and a
            /// detached worker writes straight into a file that has gone past no
            /// such door. Detaching such a row would put every occurrence of a
            /// resolved credential the worker echoes into the records store, and
            /// then into the sealed generation, and then into `dispatch_output`.
            ///
            /// A redactor bolted onto the read would not fix it: by then the
            /// bytes are already on the disk, and what is on the disk is what an
            /// attacker or a backup has. So the answer is to say no, by name,
            /// with the row named so the fix is obvious — run this row attached,
            /// or take the credential off it.
            case detachedWithCredential(named: String)
            /// Asked to detach a conversation.
            ///
            /// A turn-taking worker is held together by ONE OPEN PIPE: the next
            /// turn is written down it, and closing it is how the worker is told
            /// the conversation is over. A detached worker's stdin is a file it
            /// read once and reached the end of, and there is no descriptor for
            /// a later cowork to inherit — so `dispatch_reply` would have
            /// nowhere to write and `dispatch_finish` nothing to close.
            ///
            /// Said plainly instead of degraded silently, which is the same rule
            /// `interactiveNotSupported` keeps: a caller handed an identifier for
            /// a conversation that can never take a second turn learns the
            /// difference far too late.
            case detachedConversation(named: String)
            /// The row selects a driver no reviewed registry holds. The
            /// registry is CLOSED, so this comes from membership and never from
            /// a syntax check a plausible name would pass.
            case sessionDriverNotReviewed(named: String, driver: String, reviewed: [String])
            /// The row selects a reviewed driver that runs on the row's own
            /// continuation contract, and the row declares none of it.
            ///
            /// A separate refusal from `sessionDriverNotReviewed` because it is
            /// a different mistake with a different fix: the driver is real and
            /// the ROW is short of the two keys it runs on. Refused here rather
            /// than at load for the reason the reviewed check is here — the
            /// loader deliberately never consults the closed registry, so a
            /// requirement that belongs to one driver cannot be asked there
            /// without changing what a file naming an unreviewed driver does.
            case sessionDriverNeedsContinuation(named: String, driver: String)
            /// Asked a MODEL for a conversation. Clause 8 puts interactive out
            /// of this bite entirely, and unspecified here has a specific bad
            /// shape: a one-shot request is sent, the caller is handed a
            /// live-looking identifier, and they wait for a turn that is never
            /// coming.
            case interactiveNotRelayed(named: String)
            /// The provider speaks a dialect this build does not relay. Refused
            /// rather than attempted, because a request in the wrong shape
            /// still puts the caller's task and their credential on the wire.
            case dialectNotRelayed(named: String, declared: String, relayed: String)
            /// A workspace was granted to a model. There is no process to put
            /// anywhere, and applying the grant to nothing while answering as
            /// though it had been honoured is the silent degradation ADR 016
            /// clause 4 forbids.
            case workspaceMeansNothingToAModel(named: String)
            /// The provider declares a credential and the reference resolves to
            /// nothing. NEVER carries the value: diagnostics are one of the
            /// sinks a secret may not enter (ADR 006 clause 4).
            case credentialUnresolvable(named: String, reference: CredentialReference)
            /// The provider declares a credential and its SOURCE could not
            /// answer: unreadable, untrustworthy, past the ceiling or
            /// malformed. Kept apart from `credentialUnresolvable` because "you
            /// never set this" and "the key is there and cowork could not use
            /// it" are different statements with different fixes — and
            /// collapsing them is the false statement ADR 032 exists to stop.
            case credentialSourceFaulted(named: String, reference: CredentialReference,
                                         fault: CredentialFault)
            /// The prose itself cannot be carried: it instructs nothing, or it
            /// is over the ceiling and cowork does not deliver a rule in
            /// pieces. A fact about the PROSE, so it refuses a model dispatch
            /// exactly as it refuses a worker.
            case standingUnusable(StandingProse.Refusal)
            /// Asked to follow up a dispatch nobody minted. Its own case rather
            /// than the store's, so the caller reads it in `follow_up`'s own
            /// voice alongside the seven refusals below.
            case noSuchPredecessor(String)
            /// A dispatch still running has no handle to give. It is not a
            /// FAILURE of the predecessor and says so: the fix is to wait.
            case predecessorNotTerminal(String, state: String)
            /// ADR 016 clause 4 names it: a worker that stopped because it
            /// could not proceed is not a conversation to continue. What must
            /// change is the grant, not the next thing said to the worker.
            case predecessorBlocked(String)
            /// The backend declared no mechanism cowork operates, or the run
            /// produced no handle. Either way there is nothing to send back,
            /// and a guess is not a handle.
            case noContinuationHandle(String, backend: String)
            /// The backend that issued the handle is not one this project may
            /// name now. A profile change is a decision somebody made, and it
            /// is not follow_up's to overrule.
            case backendNotVisibleNow(named: String, visible: [String])
            /// The issuer moved. Carries the DIFF field by field, because a
            /// refusal that says only "no" makes the caller guess — and a
            /// caller guessing is a user who is never asked.
            case backendChanged(predecessor: String, was: String, now: String,
                                differences: [ContinuationFingerprint.Difference])
            /// A continuation into a directory that no longer validates is not
            /// the same work, and inheriting is not the same as improvising.
            case inheritedWorkspaceGone(path: String, because: String)
            /// A model dispatch is one bounded request that keeps no provider
            /// continuation handle. Refused BY NAME rather than as a missing
            /// handle: the caller learns this is a shape follow_up does not
            /// serve, not that one run was unlucky.
            case endpointHasNoContinuation(named: String)
            /// Standing prose for a row with no mechanism cowork OPERATES.
            /// Refused rather than accepted, because rules no worker will ever
            /// read look exactly like rules that did not help — and ADR 025
            /// clause 4 makes the absence a capability fact a caller can find
            /// out about before dispatching.
            case standingNotWired(named: String)
            /// A route that takes its model at dispatch time was selected, and
            /// no model was named. Providers always have this shape; CLI rows
            /// opt into it by declaring `model_args`.
            ///
            /// A MEASURED bug rather than a hypothetical: spiked 2026-08-09
            /// against the real binary, a `[cli.zen]` carrying `{model}`,
            /// dispatched as `zen`, SPAWNED — and the worker was handed
            /// `-m opencode/{model}` verbatim. It cannot be a warning: a
            /// dispatch that gets a model nobody chose is cowork stating
            /// something it had not established.
            case modelRequired(named: String)
            /// A CLI route was selected, the row declares no `model_args`, and
            /// a model was named.
            ///
            /// Refused rather than dropped, and the difference is the whole
            /// point: a build that dropped it would run whatever the row was
            /// baked with and answer as though the caller's model had been
            /// honoured.
            case modelNotDeclared(named: String, row: String)
            /// A dispatch to a provider-fronting row named a provider that
            /// row does not front. Carries the list it DOES front, so the
            /// caller is told the answer rather than sent to read the file.
            case providerNotFronted(named: String, row: String, provider: String,
                                    fronted: [String])
            /// A bare dispatch to a provider-fronting row.
            ///
            /// Refused rather than run with no credential. A harness fronting
            /// several providers has a default of its own, and running it there
            /// is a choice of provider — and therefore of account, of billing
            /// and of which key would have been needed — that the caller did
            /// not make. Cowork does not make it for them.
            case providerRequired(named: String, fronted: [String])
            /// An effort was named against a row that declares no `effort_args`.
            /// The model's twin, and refused for the same reason: dropping it
            /// would run the row at whatever effort it was baked with while the
            /// caller believed they had chosen.
            case effortNotDeclared(named: String, row: String)
            /// A tool server was named against a row that declares none of the
            /// `mcp_*` fragments. The effort's twin, and refused for the same
            /// reason: dropping it would run a worker with none of the tools its
            /// caller asked for, and the failure would look like the model being
            /// unhelpful rather than like cowork having said nothing.
            case toolServersNotDeclared(named: String, row: String)
            /// A name that is not a server the OWNER declared.
            ///
            /// THE REFUSAL THIS WHOLE MECHANISM IS FOR. A dispatch names a
            /// server and never defines one, so a name nobody wrote down has
            /// nothing behind it — and cowork refuses it BY NAME, before
            /// anything is spawned, listing what does exist. `declared` is
            /// sorted so two callers making the same mistake are told the same
            /// thing.
            case toolServerUnknown(named: String, declared: [String])
            /// A named server whose command could not be frozen to an absolute
            /// pathname when the snapshot loaded. Its own refusal rather than
            /// `toolServerUnknown`: the NAME exists in the user's own file, and
            /// telling them it does not would send them to fix the wrong line.
            case toolServerUnrunnable(named: String, because: String)
            /// One server named twice in one dispatch. Refused rather than
            /// de-duplicated, on the rule tags keep: one spelling already asks
            /// for the server, and a caller who wrote it twice meant something
            /// cowork cannot guess.
            case toolServerNamedTwice(named: String)
            /// A row whose harness reads its servers from a file in its own
            /// directory was asked for servers into a workspace that is the
            /// CALLER'S. Cowork never writes into a caller's tree — a
            /// `.cursor/mcp.json` in a repository is a file that gets committed
            /// — so the dispatch is refused by name rather than the servers
            /// dropped or the tree written into.
            case toolServersNeedAProvisionedWorkspace(row: String, file: String)
            /// An inline environment key that decides what runs, who it runs
            /// as, or what is loaded before the server's own code. Refused by
            /// the same rule and through the same function a `[mcp.*.env]` line
            /// meets at load: a dispatch handing a server
            /// `DYLD_INSERT_LIBRARIES` is defining what runs, which is the one
            /// thing a dispatch may never do.
            case toolServerEnvironmentProtected(named: String, key: String)
            /// An inline environment key shaped like a credential. Refused
            /// because on the repeated-flag route the value WILL be in argv,
            /// which every process running as this user can read — and a tool
            /// argument is logged besides. ADR 006 clause 1's answer, on the
            /// newest road to it.
            case toolServerEnvironmentCarriesASecret(named: String, key: String, instead: String)
            /// More inline environment than a request may carry. This text is
            /// worker-supplied and it is written into a durable record every
            /// later process reads, so it is bounded where it arrives rather
            /// than trusted because it came from an agent.
            case toolServerEnvironmentTooLarge(named: String, because: String)
            /// A named server carries an environment and the row has no way to
            /// deliver one.
            ///
            /// Never dropped, and this is the one where dropping looks most
            /// harmless: the server starts, and then fails inside the worker
            /// because a variable it needed was not there. What the caller sees
            /// is a broken tool.
            case toolServerEnvironmentNotCarried(named: String, row: String)
            /// A teardown was declared for a workspace cowork will not own.
            /// Only a provisioned directory is cowork's to remove (ADR 027
            /// clause 1); a declaration against a caller grant or no directory
            /// at all is refused by name rather than recorded and never run.
            case teardownNeedsProvisionedWorkspace
            /// A teardown command with no elements. There is nothing to run,
            /// and recording an empty argv would be a declaration that looks
            /// honoured and never happens.
            case teardownCommandEmpty
            /// The command's first element is not an absolute path. The hook
            /// runs from cowork's own directory long after the dispatch, so a
            /// relative image would resolve against a directory the caller
            /// never chose — the same wall the spawn's absolute-image rule
            /// holds, held here at declaration where it can still refuse.
            case teardownExecutableNotAbsolute(argument: String)
            /// The declared ending set omits `succeeded`. The set is
            /// widen-only (ADR 027 clause 4): the default is the floor, and a
            /// set that drops it is a policy this build does not serve.
            case teardownEndingsMustIncludeSucceeded
            /// The declared ending set names a state that is not terminal —
            /// `awaiting_input` included, which is a live worker between turns
            /// and never an ending (ADR 018 clause 1).
            case teardownEndingNotTerminal(named: String)
            /// The declared ending set names a word the lifecycle does not
            /// hold. Refused rather than skipped: a silently dropped name is a
            /// policy the caller believes is in force and is not.
            case teardownEndingUnknown(named: String)
            /// The declared ending set names a state twice. Refused rather
            /// than de-duplicated, so a declaration that was machine-edited
            /// and half-meant is learned about instead of guessed at.
            case teardownEndingDuplicated(named: String)
            /// A teardown argv element CONTAINS `{workspace}` without being
            /// exactly it. The token substitutes whole-element only, on the
            /// invocation grammar's own rule; an entangled element would reach
            /// the hook verbatim, pointing it at a path that does not exist.
            case teardownArgumentEntanglesWorkspace(argument: String)
            /// R1: the predecessor declared a teardown, ended in its recorded
            /// set, and its directory is gone or going. A follow-up inherits
            /// the predecessor's workspace (ADR 014 clause 9), and there is
            /// nothing left to inherit — refused on birth- and terminal-frozen
            /// facts rather than on whatever the filesystem happens to say
            /// mid-reclaim.
            case predecessorTornDown(String)
            /// R2: a caller grant that resolves UNDER cowork's own workspace
            /// root. A grant inside the root cowork reclaims from is either a
            /// name collision waiting to become a wrong delete or a caller
            /// adopting a directory cowork owns; the class stays closed only
            /// if it is refused at dispatch, by name.
            case grantUnderCoworkRoot(path: String)
        }

        /// Cowork could not do its part. The caller did nothing wrong.
        public enum Fault: Equatable, Sendable {
            case persistence(String)
            case spawn(String)
            /// The worker could not be started AND its ending could not be
            /// written down. Both, because they are independent facts and the
            /// second is the more serious of the two: a caller told only about
            /// the spawn would not know that `status` is about to go on
            /// claiming a worker that never existed is still running.
            case spawnAndCouldNotRecord(spawn: String, persistence: String)
            /// Cowork could not claim, write or write DOWN the carrier its own
            /// design says it owns. A fault and never a refusal: the caller's
            /// prose was fine and cowork chose the path.
            case standing(String)
            /// Cowork could not claim or write the MCP config file its own
            /// design says it owns. A fault and never a refusal, exactly as the
            /// standing carrier's is: the caller's server names were fine and
            /// cowork chose where the file goes.
            case toolServerConfig(String)
        }

        case refused(Refusal)
        case fault(Fault)

        /// One stable word a client can branch on.
        ///
        /// The transport has only "this is an error", so without this the
        /// difference between "your request was wrong" and "cowork broke"
        /// survives only in English prose nobody can reliably parse. It is
        /// here rather than in the MCP layer because it is the same
        /// distinction the ADRs draw, not a presentation choice.
        public var kind: String {
            switch self {
            case .refused: "refused"
            case .fault: "fault"
            }
        }

        public var message: String {
            switch self {
            case .refused(.emptyTask):
                "empty task"
            case .refused(.emptyIntent):
                """
                empty intent: say what this dispatch is FOR, in about five words                 and in the words of whoever is watching — "chasing the token bug".                 A blank one leaves the work unrecognisable on any panel showing it.
                """
            case let .refused(.oversizedIntent(bytes, ceiling)):
                """
                intent too long: \(bytes) bytes against a ceiling of \(ceiling). It is a                 label a person reads at a glance, not the work — the work goes in                 `task`. Refused rather than trimmed, because a label cut mid-thought                 tells the reader less than a shorter one would have.
                """
            case let .refused(.noSuchBackend(named, configured)):
                "no such backend: \(named). Configured backends: \(configured.joined(separator: ", "))"
            case let .refused(.maskedBackend(named, visible)):
                """
                backend not available to this project: \(named). It is configured \
                globally but the selected profiles do not include it. Available \
                here: \(visible.joined(separator: ", "))
                """
            case let .refused(.backendNotRunnable(named, because)):
                """
                backend cannot be run by this build: \(named) (\(because)). The row \
                is in your configuration; what is missing is a way to run it.
                """
            case let .refused(.unusableConfiguration(detail)):
                "the configuration could not be resolved: \(detail)"
            case .refused(.unrepresentableArgument):
                "an argument contains a NUL byte, which argv cannot carry"
            case let .refused(.interactiveNotSupported(named)):
                """
                interactive is not something \(named) can do: the row selects no reviewed \
                session driver, so it holds no conversation. Dispatch it one-shot, or give \
                the row a [cli.\(named).session] driver a reviewed registry holds.
                """
            case let .refused(.detachedWithCredential(named)):
                """
                detached is refused for \(named): the row hands its worker a credential \
                cowork resolved, and a detached worker writes straight to a file that \
                nothing redacts on the way in — so the resolved value would reach the \
                records store and every transcript read out of it. Dispatch this row \
                attached, or take the credential off the row.
                """
            case let .refused(.detachedConversation(named)):
                """
                detached is refused for \(named): a conversation is held together by one \
                open pipe — the next turn is written down it, and closing it is how the \
                worker is told the conversation is over — and a detached worker has no \
                such channel for anybody to inherit. Dispatch it attached, or dispatch \
                it one-shot detached.
                """
            case let .refused(.sessionDriverNotReviewed(named, driver, reviewed)):
                """
                interactive is refused for \(named): \(driver) is not a reviewed session \
                driver, and the registry is closed — a plausible name is not a reviewed one. \
                Reviewed drivers: \(reviewed.joined(separator: ", "))
                """
            case let .refused(.sessionDriverNeedsContinuation(named, driver)):
                """
                \(ResumePerTurnSession.needsContinuation): interactive is refused for \
                \(named): \(driver) runs a conversation as one process per turn, on the \
                row's own continuation contract, and this row declares none of it. Give \
                [cli.\(named)] both continuation_field, where the handle is read from, and \
                resume_args carrying {resume}, how it goes back — the same two keys a \
                resume needs. One without the other is a mechanism cowork cannot operate.
                """
            case let .refused(.interactiveNotRelayed(named)):
                """
                interactive is not something \(named) can do: a model dispatch is one \
                bounded request and the answer that comes back, so there is no turn to \
                take and nothing to reply to. Dispatch it one-shot.
                """
            case let .refused(.dialectNotRelayed(named, declared, relayed)):
                """
                \(named) cannot be dispatched by this build: its provider declares the \
                \(declared) dialect and cowork relays \(relayed) only. The row is in your \
                configuration and nothing about it is wrong — it is ahead of what has been \
                built, and a request in the wrong dialect would put your task on the wire \
                for a host that does not speak it.
                """
            case let .refused(.workspaceMeansNothingToAModel(named)):
                """
                a workspace is the directory a WORKER is started in, and \(named) starts \
                none: a model dispatch is one request to a configured host. Dispatch it \
                with a null workspace, which is what applying no directory action already \
                means.
                """
            case let .refused(.credentialUnresolvable(named, reference)):
                """
                \(CredentialOutcome.absent.rawValue): \(named) needs a credential nothing \
                defines. \(reference.form.rawValue):\(reference.name) is named by neither the \
                process environment nor the credential file beside the configuration. Nothing \
                was sent — the task does not leave the machine without it.
                """
            case let .refused(.credentialSourceFaulted(named, reference, fault)):
                """
                \(fault.message) — so \(named)'s \
                \(reference.form.rawValue):\(reference.name) could not be resolved. The key may \
                well be on this machine; what cowork could not do is use it, which is a \
                different statement and a different fix from the reference naming nothing. \
                Nothing was sent — the task does not leave the machine without its credential.
                """
            case let .refused(.unusableWorkspace(because)):
                "unusable workspace: \(because)"
            case let .refused(.standingUnusable(refusal)):
                refusal.message
            case let .refused(.standingNotWired(named)):
                """
                cli.standing-not-wired: standing instructions are not something \(named) can \
                carry. Cowork operates the mechanism only where a row declares BOTH \
                `standing_file` and `standing_args` — with one of them, the pointer would live \
                in the agent's own configuration, which cowork has no way to observe, and with \
                neither there is nothing to point at all. Nothing was started: rules no worker \
                will ever read look exactly like rules that did not help.
                """
            case let .refused(.noSuchPredecessor(id)):
                "no such dispatch: \(id)"
            case let .refused(.predecessorNotTerminal(id, state)):
                """
                follow_up.predecessor_not_terminal: \(id) is \(state), and a dispatch still \
                running has no handle to give. Wait for it to end — `dispatch_wait` holds for \
                exactly \
                that — and follow it up then.
                """
            case let .refused(.predecessorBlocked(id)):
                """
                follow_up.predecessor_blocked: \(id) stopped because it could not proceed, and \
                ADR 016 clause 4 names that as something other than an ending to carry on from. \
                What must change is the grant, not the next thing said to the worker.
                """
            case let .refused(.noContinuationHandle(id, backend)):
                """
                follow_up.no_continuation_handle: \(id) left no continuation handle. Either \
                \(backend) declares no mechanism cowork operates — it needs BOTH \
                `continuation_field` and `resume_args` — or the run produced no handle at all. \
                There is nothing to send back, and a guess is not a handle.
                """
            case let .refused(.backendNotVisibleNow(named, visible)):
                """
                follow_up.backend_not_visible: \(named) issued this handle and is not a backend \
                this project may name now. A profile change is a decision somebody made and it \
                is not follow_up's to overrule; the record itself is ordinary history and \
                `dispatch_list` \
                still finds it. Available here: \(visible.joined(separator: ", "))
                """
            case let .refused(.backendChanged(predecessor, was, now, differences)):
                """
                follow_up.backend_changed: the backend that issued this handle is not the one \
                configured now.
                \(differences.map(\.rendered).joined(separator: "\n"))
                predecessor: \(predecessor)
                predecessor-fingerprint: \(was)
                current-fingerprint: \(now)
                Ask your user, then call follow_up again with acknowledge_changed_backend naming \
                this exact transition — predecessor, predecessor_fingerprint and \
                current_fingerprint, all three — or dispatch fresh. Cowork asks nobody: it is a \
                server with no user, and it will not decide which of these differences matters.
                """
            case let .refused(.inheritedWorkspaceGone(path, because)):
                """
                follow_up.workspace_gone: the workspace this dispatch would inherit no longer \
                validates: \(path) (\(because)). A continuation into a directory that is not \
                there is not the same work, and inheriting is not the same as improvising.
                """
            case let .refused(.endpointHasNoContinuation(named)):
                """
                follow_up.endpoint_has_no_continuation: \(named) is a model, and a model \
                dispatch in this build is one bounded request that keeps no provider \
                continuation handle. Handing back a fresh request under a lineage pointer is the \
                silent degradation ADR 016 clause 4 forbids, so it is refused by name instead. \
                Dispatch it again, or follow up a CLI dispatch.
                """
            case let .refused(.modelRequired(named)):
                """
                dispatch.model_required: \(named) takes its model at dispatch time, so there is \
                no concrete backend until a caller names one. Dispatch \(named)/<model> instead. \
                Nothing was started: cowork will neither leave a model slot unset nor guess a \
                model nobody chose.
                """
            case let .refused(.modelNotDeclared(named, row)):
                """
                dispatch.model_not_declared: \(named) names a model and \(row) declares no \
                `model_args`, so there is nowhere to put one. Cowork will not drop it and run \
                whatever the row was baked with — dispatch \(row) on its own, or give the row a \
                `model_args` naming `{model}`.
                """
            case let .refused(.providerNotFronted(named, row, provider, fronted)):
                """
                dispatch.provider_not_fronted: \(named) names the provider \(provider), and \
                \(row) does not front it. It fronts: \(fronted.joined(separator: ", ")). \
                Nothing was started — a worker handed no credential, or somebody else's, is \
                worse than a refusal that names the fix.
                """
            case let .refused(.providerRequired(named, fronted)):
                """
                dispatch.provider_required: \(named) fronts several providers, so there is no \
                concrete backend until a caller names one — and the key the worker is handed \
                depends on which. Dispatch \(named)/<provider>/<model> instead, naming one of: \
                \(fronted.joined(separator: ", ")). Nothing was started: cowork will not pick a \
                provider, and therefore an account and a key, that nobody chose.
                """
            case let .refused(.effortNotDeclared(named, row)):
                """
                dispatch.effort_not_declared: \(named) names an effort and \(row) declares no \
                `effort_args`, so there is nowhere to put one. Cowork will not drop it and run \
                whatever the row was baked with — dispatch \(row) without an effort, or give the \
                row an `effort_args` naming `{effort}`.
                """
            case let .refused(.toolServersNotDeclared(named, row)):
                """
                dispatch.tool_servers_not_declared: \(named) names a tool server and \(row) \
                declares no `mcp_args` or `mcp_server_args`, so there is nowhere to put one. \
                Cowork will not drop it and run a worker without the tools you asked for — \
                dispatch \(row) with no `tool_servers`, or give the row the fragments its \
                program takes.
                """
            case let .refused(.toolServerUnknown(named, declared)):
                """
                dispatch.tool_server_unknown: there is no MCP server called \(named). A dispatch \
                NAMES a server the owner declared in `[mcp.<name>]` and never defines one, so a \
                name nobody wrote down has nothing behind it. \
                \(declared.isEmpty
                    ? "This configuration declares no servers at all."
                    : "Declared: " + declared.joined(separator: ", ") + ".")
                """
            case let .refused(.toolServerUnrunnable(named, because)):
                """
                dispatch.tool_server_unrunnable: the MCP server \(named) is declared and its \
                command could not be resolved: \(because). The name is in your own \
                configuration; the command it points at is what needs fixing. Nothing was \
                started.
                """
            case let .refused(.toolServersNeedAProvisionedWorkspace(row, file)):
                """
                dispatch.tool_servers_need_provisioned_workspace: \(row) hands its worker \
                servers as a file it reads from its own directory (\(file)), and cowork writes \
                that file only into a workspace it provisioned — never into a caller's tree, \
                where it would be committed. Dispatch with `workspace: "provisioned"`, or name \
                no tool servers. Nothing was started.
                """
            case let .refused(.toolServerNamedTwice(named)):
                """
                dispatch.tool_server_named_twice: \(named) is named more than once, and one \
                spelling already asks for it.
                """
            case let .refused(.toolServerEnvironmentNotCarried(named, row)):
                """
                dispatch.tool_server_environment_not_carried: the MCP server \(named) declares \
                an environment and \(row) has no way to deliver one — it declares neither \
                `mcp_args`, which writes a config file carrying it, nor `mcp_env_args`, which \
                passes one entry at a time. Cowork will not start the server without the \
                variables it was declared with: it would fail inside the worker and look like a \
                broken tool.
                """
            case let .refused(.toolServerEnvironmentProtected(named, key)):
                """
                dispatch.tool_server_environment_protected: \(key) may not be set on the MCP \
                server \(named). A dispatch may point a declared server at its own project — \
                `ORACLE_ROOT_DIR`, `ORACLE_AGENT`, any ordinary variable — but this key decides \
                what runs, who it runs as, or what is loaded before the server's own code, and \
                setting it would be DEFINING the server rather than naming it. The same key is \
                refused in `[mcp.<name>.env]` at load, by the same rule. Nothing was started.
                """
            case let .refused(.toolServerEnvironmentCarriesASecret(named, key, instead)):
                """
                dispatch.tool_server_environment_carries_a_secret: \(key) looks like a \
                credential, so it is refused on the MCP server \(named) rather than carried. A \
                value sent here rides in a tool argument that is logged, and on a repeated-flag \
                harness it lands in an argv every process running as this user can read. Declare \
                it in the owner's own configuration as \(instead) instead. Nothing was started.
                """
            case let .refused(.toolServerEnvironmentTooLarge(named, because)):
                """
                dispatch.tool_server_environment_too_large: the environment for the MCP server \
                \(named) is \(because). An inline environment points a declared server at this \
                piece of work — a project root, an agent's name, a mode word — and it is \
                written into this dispatch's durable record, so it is bounded. Nothing was \
                started.
                """
            case .refused(.teardownNeedsProvisionedWorkspace):
                """
                dispatch.teardown_needs_provisioned_workspace: a teardown can only be declared \
                beside workspace "provisioned". Only a directory cowork created is cowork's to \
                remove — a caller-supplied workspace is never provisioned and never torn down \
                (ADR 027 clause 1). Nothing was started.
                """
            case .refused(.teardownCommandEmpty):
                """
                dispatch.teardown_command_empty: the teardown command has no elements, so there \
                is nothing to run. Declare the command as a non-empty argv array whose first \
                element is an absolute path, or omit `teardown` entirely — an undeclared \
                dispatch keeps its directory, which is a choice, not an error. Nothing was \
                started.
                """
            case let .refused(.teardownExecutableNotAbsolute(argument)):
                """
                dispatch.teardown_executable_not_absolute: the teardown command's first element \
                is `\(argument)`, which is not an absolute path. The command runs from cowork's \
                own directory long after the dispatch, so a relative image would resolve against \
                a directory nobody chose. Nothing was started.
                """
            case .refused(.teardownEndingsMustIncludeSucceeded):
                """
                dispatch.teardown_endings_must_include_succeeded: the `on` set is widen-only. \
                `succeeded` is the default and the floor (ADR 027 clause 4) — a set without it \
                is a policy this build does not serve. Nothing was started.
                """
            case let .refused(.teardownEndingNotTerminal(named)):
                """
                dispatch.teardown_ending_not_terminal: `\(named)` is not a terminal state, so \
                teardown can never run on it — a live dispatch's directory is a directory its \
                worker may still be using. The six endings are succeeded, failed, cancelled, \
                needs_input, blocked and timed_out. Nothing was started.
                """
            case let .refused(.teardownEndingUnknown(named)):
                """
                dispatch.teardown_ending_unknown: `\(named)` names no ending this lifecycle \
                holds. The six endings are succeeded, failed, cancelled, needs_input, blocked \
                and timed_out — refused rather than skipped, because a silently dropped name is \
                a policy you believe is in force and is not. Nothing was started.
                """
            case let .refused(.teardownEndingDuplicated(named)):
                """
                dispatch.teardown_ending_duplicated: `\(named)` appears more than once in the \
                `on` set. Refused rather than de-duplicated, so a declaration that was edited \
                by machine and half-meant is learned about rather than guessed at. Nothing was \
                started.
                """
            case let .refused(.teardownArgumentEntanglesWorkspace(argument)):
                """
                dispatch.teardown_argument_entangles_workspace: `\(argument)` contains \
                {workspace} without being exactly it. The token substitutes whole-element only, \
                so this element would reach your command verbatim, pointing it at a path that \
                does not exist. Make the token its own argv element. Nothing was started.
                """
            case let .refused(.predecessorTornDown(id)):
                """
                follow_up.predecessor_torn_down: \(id) declared a teardown and ended in its \
                recorded set, so its provisioned directory is gone or going. A follow-up \
                inherits the predecessor's workspace, and there is nothing left to inherit — \
                dispatch fresh with workspace "provisioned" instead.
                """
            case let .refused(.grantUnderCoworkRoot(path)):
                """
                dispatch.workspace_under_cowork_root: \(path) resolves inside cowork's own \
                workspace root, which cowork provisions and reclaims. A caller grant in there \
                is either a collision with a name cowork owns or a directory a reclaim may \
                remove; grant a directory outside cowork's root, or dispatch with workspace \
                "provisioned" and let cowork make one. Nothing was started.
                """
            case let .fault(.persistence(detail)):
                "the dispatch could not be recorded: \(detail)"
            case let .fault(.spawn(detail)):
                "the worker could not be started: \(detail)"
            case let .fault(.spawnAndCouldNotRecord(spawn, persistence)):
                """
                the worker could not be started: \(spawn). The dispatch could \
                also not be marked as ended: \(persistence) — so its record \
                still says running, and nothing is coming back to finish it.
                """
            case let .fault(.standing(detail)):
                """
                the standing instructions could not be carried: \(detail). Nothing was \
                started — a worker launched without the rules its caller asked for is a worker \
                working under rules nobody chose.
                """
            case let .fault(.toolServerConfig(detail)):
                """
                the MCP config could not be written: \(detail). Nothing was started — a worker \
                launched without the tool servers its caller named would be working with tools \
                nobody chose, and the shortfall would look like the model declining to use them.
                """
            }
        }
    }

    private let configuration: Configuration
    /// The one authority over every record this dispatcher writes. It admits
    /// the dispatch, decides whether it may launch, and owns every ending after
    /// that — which is what stops a dispatch having two things able to say how
    /// it finished (ADR 018 clauses 4 and 5).
    private let registry: Registry
    private let control: any ProcessControl
    /// The eyes of the containment survey, handed to every guardian this
    /// dispatcher builds (ADR 022 clause 7). Injected like `control` and for
    /// the same reason — and defaulted to `nil` rather than to the real seam,
    /// deliberately. A dispatcher driven by a FAKE control holds pids that
    /// were minted, never spawned; a real survey run against those numbers
    /// would ledger whatever real process happens to wear one — the identity
    /// check then confirms the stranger against its own start time — and kill
    /// it. The composition root that spawns real workers passes the real
    /// discovery explicitly, so the mismatch cannot be assembled by default.
    private let discovery: (any ProcessDiscovery)?
    /// A FRESH delivery for each dispatch, which is why this is a factory and
    /// not one source. A guardian gives its source up when its run ends, and a
    /// shared one given up that way would stop the deliveries every other live
    /// dispatch is still waiting on — one worker finishing would silence the
    /// rest.
    private let events: @Sendable () -> any ProcessEventSource
    private let workspaces: Workspaces
    /// Cowork's own root for explicitly provisioned dispatch directories.
    /// Optional so a dispatcher that never receives the explicit selection
    /// does not acquire filesystem authority merely by being constructed.
    private let workspaceRoot: WorkspaceRoot?
    /// The minting seam used only to stage a deterministic occupied leaf in a
    /// dispatch test. Production callers always receive the default UUID mint.
    private let makeDispatchID: @Sendable () -> DispatchID
    /// Where a provider's credential is looked up when the moment comes.
    ///
    /// A seam, because resolution is I/O — and because "a missing credential
    /// stops the dispatch" must not be a rule whose test depends on the machine
    /// it runs on.
    private let credentials: any Credentials
    /// What every live capture this dispatcher starts may hold between them.
    ///
    /// One per dispatcher rather than one per process, because it is the same
    /// scope the configuration snapshot has: the budget comes off the snapshot,
    /// and a shared global would mean one test's dispatches spending another's
    /// commitment.
    private let liveMemory: LiveCaptureMemory
    /// How long each guardian this dispatcher starts waits for the task
    /// hand-over to settle before answering `undetermined`.
    ///
    /// Carried through for the reason the guardian's own bound is injectable:
    /// a test about "a task the worker never took is not a success" is about
    /// the VERDICT, and under parallel load the writer's EPIPE can land after
    /// the default bound — which turns the rule's test into a race with a
    /// timer. Production callers take the default and nothing about it moves.
    private let handOverBound: Duration
    /// The accepting cowork process and the one kernel observation primitive
    /// used to record its origin. The walk itself stays here, so every route
    /// applies identical policy to the same raw facts.
    private let originProcessID: pid_t
    private let readOriginProcess: @Sendable (pid_t) -> (
        startedAt: ProcessStartTime,
        parentProcessID: pid_t,
        command: String?,
        terminal: String?
    )?
    private let originEnvironment: [String: String]
    private let originWorkingDirectory: String

    /// The dispatcher one CONNECTION accepts through.
    ///
    /// Everything about WHO is asking is a parameter here, and that is the
    /// daemon's whole identity story. One cowork process serving many sessions
    /// must stamp each record with the session's own marks, never with its own:
    /// `originProcessID` is the shim holding that session's stdio, so the
    /// launcher walk starts at the client's child and reports the client's
    /// terminal; `originEnvironment` and `originWorkingDirectory` are the
    /// session's, so its tmux pane, its agent session, its project and its
    /// `env:NAME` credentials are the ones a dispatch runs under.
    ///
    /// The process reader stays the real one — the walk is the same walk, from a
    /// different row.
    public init(
        configuration: Configuration,
        registry: Registry,
        control: any ProcessControl = RealProcessControl(),
        credentials: any Credentials,
        workspaceRoot: WorkspaceRoot?,
        discovery: (any ProcessDiscovery)?,
        originProcessID: pid_t,
        originEnvironment: [String: String],
        originWorkingDirectory: String,
        lineage: Lineage
    ) {
        self.init(configuration: configuration, registry: registry, control: control,
                  events: { RealProcessEventSource() }, workspaces: FileSystemWorkspaces(),
                  credentials: credentials, workspaceRoot: workspaceRoot,
                  discovery: discovery, handOverBound: Guardian.handOverBound,
                  originProcessID: originProcessID,
                  readOriginProcess: RealDispatchOriginProcessTable.read,
                  originEnvironment: originEnvironment,
                  originWorkingDirectory: originWorkingDirectory,
                  makeDispatchID: { DispatchID() }, lineage: lineage)
    }

    public init(
        configuration: Configuration,
        registry: Registry,
        control: any ProcessControl = RealProcessControl(),
        events: @escaping @Sendable () -> any ProcessEventSource = { RealProcessEventSource() },
        workspaces: Workspaces = FileSystemWorkspaces(),
        credentials: any Credentials = EnvironmentCredentials(),
        workspaceRoot: WorkspaceRoot? = nil,
        discovery: (any ProcessDiscovery)? = nil,
        handOverBound: Duration = Guardian.handOverBound,
        lineage: Lineage = .minted()
    ) {
        self.init(configuration: configuration, registry: registry, control: control,
                  events: events, workspaces: workspaces, credentials: credentials,
                  workspaceRoot: workspaceRoot, discovery: discovery,
                  handOverBound: handOverBound, originProcessID: getpid(),
                  readOriginProcess: RealDispatchOriginProcessTable.read,
                  originEnvironment: ProcessInfo.processInfo.environment,
                  originWorkingDirectory: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                      .resolvingSymlinksInPath().path,
                  makeDispatchID: { DispatchID() }, lineage: lineage)
    }

    /// The deterministic observation seam used by the origin capture tests.
    /// Production callers use the ordinary initializer above.
    public init(
        configuration: Configuration,
        registry: Registry,
        control: any ProcessControl = RealProcessControl(),
        events: @escaping @Sendable () -> any ProcessEventSource = { RealProcessEventSource() },
        workspaces: Workspaces = FileSystemWorkspaces(),
        originProcessID: pid_t,
        readOriginProcess: @escaping @Sendable (pid_t) -> (
            startedAt: ProcessStartTime,
            parentProcessID: pid_t,
            command: String?,
            terminal: String?
        )?,
        originEnvironment: [String: String],
        originWorkingDirectory: String
    ) {
        self.init(configuration: configuration, registry: registry, control: control,
                  events: events, workspaces: workspaces, credentials: EnvironmentCredentials(),
                  workspaceRoot: nil, discovery: nil, handOverBound: Guardian.handOverBound,
                  originProcessID: originProcessID, readOriginProcess: readOriginProcess,
                  originEnvironment: originEnvironment, originWorkingDirectory: originWorkingDirectory,
                  makeDispatchID: { DispatchID() }, lineage: .minted())
    }

    init(
        configuration: Configuration,
        registry: Registry,
        control: any ProcessControl = RealProcessControl(),
        events: @escaping @Sendable () -> any ProcessEventSource = { RealProcessEventSource() },
        workspaces: Workspaces = FileSystemWorkspaces(),
        credentials: any Credentials = EnvironmentCredentials(),
        workspaceRoot: WorkspaceRoot?,
        discovery: (any ProcessDiscovery)? = nil,
        handOverBound: Duration = Guardian.handOverBound,
        originProcessID: pid_t = getpid(),
        readOriginProcess: @escaping @Sendable (pid_t) -> (
            startedAt: ProcessStartTime,
            parentProcessID: pid_t,
            command: String?,
            terminal: String?
        )? = RealDispatchOriginProcessTable.read,
        originEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        originWorkingDirectory: String = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .resolvingSymlinksInPath().path,
        makeDispatchID: @escaping @Sendable () -> DispatchID,
        lineage: Lineage = .minted()
    ) {
        // Frozen here so both record sites and the CLI guardian carry the
        // single attribution this accepting server derived.
        self.lineage = lineage
        self.configuration = configuration
        self.registry = registry
        self.control = control
        self.discovery = discovery
        self.events = events
        self.workspaces = workspaces
        self.credentials = credentials
        self.workspaceRoot = workspaceRoot
        self.handOverBound = handOverBound
        self.originProcessID = originProcessID
        self.readOriginProcess = readOriginProcess
        self.originEnvironment = originEnvironment
        self.originWorkingDirectory = originWorkingDirectory
        self.makeDispatchID = makeDispatchID
        liveMemory = LiveCaptureMemory(total: configuration.retention.liveBytesTotal)
    }

    /// Start one dispatch and answer with the identifier that names it.
    ///
    /// It returns while the worker is still going. The caller holds an
    /// identifier for live work, reads it with `status`, waits for it with
    /// `wait` and stops it with `cancel` — none of which was reachable while
    /// this call blocked for the worker's whole life.
    /// How long a label may be, in UTF-8 bytes.
    ///
    /// Five words is the ask and roughly thirty bytes is what five words are;
    /// this is four times that, so a caller writing a slightly long one is not
    /// fighting the tool while a caller pasting a brief still hits a wall. It is
    /// measured in bytes rather than characters because bytes are what a panel's
    /// width and a page's budget are actually spent in.
    static let intentCeiling = 120

    /// Read cowork's own row and then parents until the first observed terminal.
    /// A vanished row, pid 1, or a cycle ends the evidence chain immediately.
    private func observedOrigin() -> DispatchOrigin? {
        guard let own = readOriginProcess(originProcessID) else { return nil }
        var launcherProcessID: pid_t?
        var launcherCommand: String?
        var terminal: String?
        var visited: Set<pid_t> = [originProcessID]
        var candidate = own.parentProcessID

        while candidate > 0, visited.insert(candidate).inserted {
            guard let process = readOriginProcess(candidate) else { break }
            if let observedTerminal = process.terminal {
                launcherProcessID = candidate
                launcherCommand = process.command
                terminal = observedTerminal
                break
            }
            if candidate == 1 { break }
            candidate = process.parentProcessID
        }

        return DispatchOrigin(processID: originProcessID, startedAt: own.startedAt,
                              launcherProcessID: launcherProcessID,
                              launcherCommand: launcherCommand, terminal: terminal,
                              tmuxPane: originEnvironment["TMUX_PANE"].flatMap {
                                  $0.isEmpty ? nil : $0
                              }, workingDirectory: originWorkingDirectory,
                              agentSession: observedAgentSession())
    }

    /// This session's agent identity, observed once at admission.
    ///
    /// The normalization itself lives on `AgentSessionIdentity`, because the
    /// lineage root now asks the same question of the same environment and the
    /// two answers must be the same answer.
    private func observedAgentSession() -> AgentSessionIdentity? {
        AgentSessionIdentity.observed(in: originEnvironment)
    }

//: @use-case:dispatch.start.identifier_returns_while_the_work_runs_elsewhere
    public func dispatch(
        task: String,
        backend name: String,
        workspace: Workspace,
        interactive: Bool = false,
        /// How hard the worker should think, when the caller names it. Refused
        /// by name against a row that declares no `effort_args`, never dropped:
        /// a caller who chose must not get whatever the row was baked with.
        effort: String? = nil,
        /// WHICH MCP TOOL SERVERS this worker gets, BY NAME — and, for a caller
        /// that needs this server pointed at this piece of work, the environment
        /// values to merge over the declaration's own for this dispatch alone.
        ///
        /// Names the owner already declared in `[mcp.<name>]`, and never a
        /// definition: a dispatch may not carry a command or an argument array,
        /// because an argument that could would let any agent able to dispatch —
        /// including one that has read a poisoned file — make cowork run
        /// anything as the user. An inline environment is not that loophole; it
        /// meets the same two locks a declared one meets at load. EMPTY is the
        /// standing answer and cowork invents no set of its own.
        toolServers: [ToolServerRequest] = [],
        standing: String? = nil,
        teardown: TeardownRequest? = nil,
        /// WHAT THIS DISPATCH IS FOR, in the handing-over caller's words — five
        /// words for a person watching a panel, never a summary cowork wrote.
        /// Optional here and REQUIRED at the tool surface: the demand is made of
        /// a caller, and this layer is also reached by tests and by roads with
        /// no caller to demand it of.
        intent: String? = nil,
        /// Human labels that group this worker with related workers. They do
        /// not alter routing or execution; readers use them to group work.
        tags: [String] = [],
        /// WHICH TEMPLATE composed `task`, when a role tool composed it
        /// (ADR 013 clause 6). `nil` is an ordinary dispatch, and it is a
        /// parameter rather than something inferred here because the composing
        /// happened above this layer — a dispatcher that guessed at a role from
        /// the shape of a task would be inventing attribution.
        role: RoleProvenance? = nil,
        /// Whether THIS dispatch's worker outlives the session that starts it,
        /// when the caller says. `nil` is a caller who did not ask, and the row
        /// then answers, and the machine behind it — see
        /// `Configuration.attachment(of:asked:)`, which holds the whole order in
        /// one place.
        workers: WorkerAttachment? = nil
    ) async throws(Failure) -> DispatchID {
        // Refusals first: every one of them happens before any side effect.

        // A NUL ends a C string, so an argument carrying one reaches the child
        // truncated — and a truncated executable path is a different program.
        guard !task.contains("\u{0}"), !name.contains("\u{0}") else {
            throw .refused(.unrepresentableArgument)
        }
        // BLANK IS NOT A TASK. A task of spaces reached a worker, which then
        // had nothing to do and no way to say so, and cowork recorded an
        // ordinary dispatch over it.
        guard UsableProse.judging(task) == .usable else {
            throw .refused(.emptyTask)
        }
        // AND THE LABEL, on the same rule and by the same validator. A blank one
        // is refused for the reason a blank task is: it is a value that says
        // nothing wearing a key that promises something. The ceiling is here
        // rather than at the tool because this is the layer every road reaches,
        // and a bound enforced on one road is a bound.
        if let intent {
            switch UsableProse.judging(intent, ceiling: Self.intentCeiling) {
            case .usable: break
            case .blank: throw .refused(.emptyIntent)
            case let .oversized(bytes):
                throw .refused(.oversizedIntent(bytes: bytes, ceiling: Self.intentCeiling))
            }
        }
        // The teardown declaration gate, with the other argument-shape refusals
        // and for their reason: BEFORE the workspace is resolved, before
        // anything is provisioned, recorded or spawned. A malformed declaration
        // refused any later would leave a directory whose teardown can never
        // run, wearing a declaration that looks honoured (ADR 027 clauses 3
        // and 4).
        let declaredTeardown = try judged(teardown, beside: workspace)
        // BEFORE the branch that decides whether this is a worker or a model,
        // because neither refusal is about a file, a flag or a carrier. They
        // are facts about the prose itself, and a build that checked them on
        // the CLI path alone would put a caller's 65537 bytes on the wire.
        // Written out rather than through `Optional.map`, which rethrows as an
        // untyped error and would lose exactly the refusal this has to name.
        var prose: String?
        if let standing {
            do {
                prose = try StandingProse.admitting(standing)
            } catch {
                throw .refused(.standingUnusable(error))
            }
        }
        let origin = observedOrigin()
        // What this project may name at all. A masked backend is refused here,
        // before anything else looks at it, and never appears among the
        // alternatives offered for a typo (ADR 011 clause 10).
        let visible: Set<String>?
        let visibleModels: Set<String>?
        do {
            visible = try configuration.visibleCLIBackends()
            visibleModels = try configuration.visibleModels()
        } catch {
            throw .refused(.unusableConfiguration("\(error)"))
        }
        let offeredProviders = Set(configuration.providers.keys.filter { provider in
            guard let visibleModels else { return true }
            return visibleModels.contains { ModelBackend($0)?.provider == provider }
        })
        let offered = Set(configuration.backends.keys
            .filter { visible?.contains($0) ?? true }
        ).union(offeredProviders).sorted()

        // RESOLUTION FIRST, and it answers with a typed ROUTE. Everything below
        // reads the route rather than re-reading the name, which is round 1's
        // finding made structural: `[cli."zen/big-pickle"]` is a legal row
        // name, it wins on the exact-name path, and it carries NO dispatch-time
        // model even though the string it was named by contains a slash. An
        // implementation reading "contains a slash" as "a model was supplied"
        // would inject `big-pickle` into a row the user named whole.
        //
        // A CLI backend goes to the guardian; a model goes to the relay,
        // because a provider row has a host, a dialect and a pointer to a
        // credential, and no executable and no argv anywhere in it.
        var backend: Descriptor
        let route: DispatchRoute
        // WHICH ROW, and WHICH MODEL, as the route decided them — the two the
        // credential gate needs to pick a fronted provider's key.
        var dispatchRow = name
        var dispatchModel: String?
        switch BackendResolution.of(name, in: configuration) {
        case let .endpointWithoutModel(provider):
            guard offeredProviders.contains(provider) else {
                throw .refused(.maskedBackend(named: provider, visible: offered))
            }
            throw .refused(.modelRequired(named: provider))
        case let .endpoint(_, model, provider):
            return try await relayed(task: task, named: name, model: model, to: provider,
                                     workspace: workspace, interactive: interactive,
                                     standing: prose, besides: offered, role: role,
                                     intent: intent, tags: tags, origin: origin)
        case let .exactCLI(row, descriptor):
            if let visible, !visible.contains(row) {
                throw .refused(.maskedBackend(named: row, visible: offered))
            }
            // A row that CAN take a model is dispatchable without one, and the
            // worker runs on whatever its own CLI defaults to.
            //
            // This used to be a refusal, and the refusal is what made a row
            // MODEL-SPECIFIC in practice: declaring `model_args` cost the row
            // its bare dispatch, so every row that wanted one stayed baked to a
            // single model — which is the duplication `model_args` exists to
            // remove. Six codex rows differing in two values were the visible
            // shape of it.
            //
            // Nothing is guessed here. `modelArguments` are appended only when
            // there IS a model (see `Invocation.building`), so a bare dispatch
            // launches the row's argv exactly as declared and the CLI chooses,
            // which is the same thing that happens for a row declaring no
            // `model_args` at all. What cowork must never do is invent a model
            // and record it as one somebody named — and it does not: the route
            // stays `exactCLI` and `status` shows no model line.
            (backend, route) = (descriptor, .exactCLI)
            dispatchRow = row
        case let .notRunnable(row, because):
            if let visible, !visible.contains(row) {
                throw .refused(.maskedBackend(named: row, visible: offered))
            }
            throw .refused(.backendNotRunnable(named: row, because: because))
        case let .cliModel(row, descriptor, model):
            // REFUSAL 2, and it cannot fire on a PROVIDER route: resolution
            // already sent `[provider.omlx]` beside a `model_args`-free
            // `[cli.omlx]` to the relay, because the CLI row makes no claim on
            // `omlx/qwen` and never did.
            guard descriptor.takesModel else {
                throw .refused(.modelNotDeclared(named: name, row: row))
            }
            // A profile must NAME the model. `.cli("zen")` grants a bare
            // dispatch to zen and nothing more — a row selector that reached
            // every model the harness gains next month is the wildcard ADR 012
            // clause 2 refuses, and `maskedBackend` is the refusal that says
            // which wall the caller hit rather than sending them to the wrong
            // file.
            let nameable: Set<String>?
            do {
                nameable = try configuration.visibleCLIModels()
            } catch {
                throw .refused(.unusableConfiguration("\(error)"))
            }
            if let nameable, !nameable.contains(name) {
                throw .refused(.maskedBackend(named: name,
                                              visible: (offered + nameable).sorted()))
            }
            (backend, route) = (descriptor, .modelCLI(row: row, model: model))
            (dispatchRow, dispatchModel) = (row, model)
        case let .cliModelNotRunnable(row, because):
            throw .refused(.backendNotRunnable(named: row, because: because))
        case .absent:
            throw .refused(.noSuchBackend(named: name, configured: offered))
        }
        // CLI credential gate: AFTER the backend is known (so `named:` is
        // honest) and BEFORE every side effect — workspace, record, spawn, and
        // any task disclosure. Order is not optional (ADR 006 clause 9):
        // protected destination first (no credential interaction), then
        // resolve, then place the secret in the child environment only.
        backend = try admittingCLICredential(into: backend, named: name,
                                             rowName: dispatchRow, model: dispatchModel)
        // Beside the interactive refusal below and for the same reason: ahead
        // of every side effect. For a backend carrying its task in argv the
        // SPAWN is the disclosure, and no later refusal takes it back.
        //
        // There is deliberately no workspace-based refusal here. The carrier
        // has a home under cowork's own records whether or not the dispatch has
        // a directory, so `standing` with `workspace = null` simply works —
        // refusing it would be cowork stating a reason its own design
        // establishes is false.
        if prose != nil, !backend.carriesStanding {
            throw .refused(.standingNotWired(named: name))
        }
        // Before the workspace is opened, before the record is written and
        // before anything is spawned. Obligation 7: the refusal comes ahead of
        // every side effect, and `list` coming back empty is not enough to
        // prove that — a build that spawned the backend, watched a session
        // handshake fail and then refused would have run the user's agent.
        var driver: SessionDriver?
        if interactive {
            guard let selection = backend.session else {
                throw .refused(.interactiveNotSupported(named: name))
            }
            guard let reviewed = SessionDriver.named(selection.driver) else {
                throw .refused(.sessionDriverNotReviewed(
                    named: name, driver: selection.driver,
                    reviewed: SessionDriver.reviewed.map(\.identifier)))
            }
            // And whether the ROW can run the driver it selected. Beside the
            // membership check and in the same position, because it is the same
            // obligation: a row that declares no continuation contract cannot
            // hold a conversation one process at a time, and finding that out
            // after turn 1 would mean the caller's task was disclosed to a
            // worker for a conversation that could never have had a turn 2.
            if reviewed == .resumePerTurn, !backend.carriesContinuation {
                throw .refused(.sessionDriverNeedsContinuation(
                    named: name, driver: reviewed.identifier))
            }
            driver = reviewed
        }
        // How this worker is held, resolved from all three layers at once, and
        // its two refusals — BEFORE the workspace is opened, before the record
        // is written, before anything is spawned. Same position as the
        // interactive gate and for its reason: for a row carrying its task in
        // argv the SPAWN is the disclosure, and no later refusal takes it back.
        //
        // AFTER the credential gate, deliberately, because the first refusal
        // asks a question only that gate can answer: `resolvedCredential` is
        // read off the descriptor `admittingCLICredential` returned, which is
        // the one that actually holds what cowork resolved for this launch.
        // BY THE ROW, never by the dispatched name. A model-aware dispatch is
        // named `row/model`, which is not a key in the configuration and never
        // was — so asking by the whole name found no row, fell through to
        // `[general]`, and every model-aware row that had written
        // `workers.attachment = "detached"` ran ATTACHED with nothing saying so.
        // Measured 2026-09-04 by the provider-fronting suite, which needed a
        // detached run to see the frozen credential reference. Same class of
        // bug as the one `launchTurn` already carries a note about, at a
        // different site.
        let attachment = configuration.attachment(of: dispatchRow, asked: workers)
        if attachment == .detached {
            // A credentialled row detaches like any other now. Its worker
            // writes into a file the ring never sees, and the sealed generation
            // is produced by running that file through the ring's own redactor
            // — see `DetachedTranscript`. The refusal that stood here until
            // 2026-09-03 made every credentialled row unable to detach, which
            // on the owner's machine was every row that mattered.
            // A conversation is one open pipe, and a detached worker has none
            // for anybody to inherit — see `detachedConversation`.
            guard driver == nil else {
                throw .refused(.detachedConversation(named: name))
            }
        }
        // What issued whatever handle this run leaves behind, measured from the
        // same snapshot the launch below is built from — so what was measured
        // and what runs cannot drift apart between the two. `nil` for a row that
        // declares no continuation mechanism, which is most of them, and no file
        // is opened for one.
        let continuation = ContinuationFingerprint
            .of(name, backend, committing: await registry.continuationCommitment())
            .map { ContinuationEvidence(fingerprint: $0) }

        // Resolved before the task is disclosed to anything: a grant cowork
        // cannot open ends the dispatch rather than starting a worker somewhere
        // nobody named. The grant is handed OVER — `launch` closes it on every
        // way out, including the ones that never reach a spawn.
        let granted: ResolvedWorkspace?
        let provisioned: (root: WorkspaceRoot, workspace: ProvisionedWorkspace)?
        if case .provisioned = workspace {
            guard let workspaceRoot else {
                throw .refused(.unusableWorkspace(
                    because: "workspace provisioning is unavailable"))
            }

            let fresh: ProvisionedWorkspace
            do {
                fresh = try workspaceRoot.provision(for: makeDispatchID())
            } catch {
                // The primitive makes an occupied leaf an error.  It remains
                // a dispatch refusal: the caller can retry without cowork
                // adopting or changing the existing directory.
                throw .refused(.unusableWorkspace(because: "\(error)"))
            }
            do {
                granted = try workspaces.resolve(.granted(path: fresh.path.path))
            } catch {
                _ = workspaceRoot.rollback(fresh)
                throw .refused(.unusableWorkspace(because: "\(error)"))
            }
            provisioned = (workspaceRoot, fresh)
        } else {
            // R2: a caller grant may not resolve under cowork's own workspace
            // root. Cowork reclaims inside that root, so a grant in there is
            // either a collision with a name cowork owns or a directory a
            // reclaim may one day remove — the class is closed HERE, before
            // `workspaces.resolve`, because the refusal is about the NAME'S
            // place and opening the directory first would be the side effect
            // the gate exists ahead of. Both sides are canonicalised the way
            // `WorkspaceRoot.init` normalises its own name, plus symlink
            // resolution, so `/tmp` and `/private/tmp` spellings cannot slip
            // the comparison either way.
            if case let .granted(path) = workspace, let workspaceRoot {
                let grant = URL(fileURLWithPath: path).standardizedFileURL
                    .resolvingSymlinksInPath().path
                let root = workspaceRoot.location.resolvingSymlinksInPath().path
                if grant == root || grant.hasPrefix(root + "/") {
                    throw .refused(.grantUnderCoworkRoot(path: path))
                }
            }
            do {
                granted = try workspaces.resolve(workspace)
            } catch {
                throw .refused(.unusableWorkspace(because: "\(error)"))
            }
            provisioned = nil
        }

        // An effort named against a row with nowhere to put one. Refused BY
        // NAME rather than dropped, on the rule the model keeps one door along:
        // running the row at whatever it was baked with, while the caller
        // believes they chose, is the silent degradation ADR 016 clause 4
        // forbids. Ahead of the launch, because for an argv row the spawn IS
        // the disclosure of the task and no later refusal takes it back.
        if effort?.isEmpty == false, !backend.takesEffort {
            throw .refused(.effortNotDeclared(named: name, row: route.row ?? name))
        }

        // And the tool servers, resolved from NAMES to what the owner declared —
        // beside the effort, ahead of the launch, and for the identical reason:
        // for an argv row the spawn IS the disclosure of the task, and no later
        // refusal takes that back.
        let resolvedToolServers = try resolvingToolServers(
            toolServers, for: backend, named: name, row: route.row ?? name)
        // A FILE-READING row may be handed servers only into a directory
        // cowork owns. The built-in `worker` server is cowork's own and its
        // absence is the status quo for these harnesses, so a dispatch that
        // NAMED nothing proceeds without a file; one that named a server is
        // refused by name, before anything is provisioned or spawned.
        if let file = backend.mcpFile, !toolServers.isEmpty, workspace != .provisioned {
            throw .refused(.toolServersNeedAProvisionedWorkspace(row: route.row ?? name, file: file))
        }

        return try await launch(task: task, named: name, with: backend, workspace: granted,
                                driver: driver, standing: prose, continuation: continuation,
                                resuming: nil, route: route, effort: effort,
                                toolServers: resolvedToolServers,
                                requested: toolServers,
                                id: provisioned?.workspace.id,
                                rollbackProvisioned: provisioned,
                                teardown: declaredTeardown,
                                role: role,
                                intent: intent,
                                tags: tags,
                                origin: origin,
                                attachment: attachment)
    }

    /// Turn the NAMES a caller gave into the servers the owner declared, or
    /// refuse by name before anything is spawned.
    ///
    /// **The rule this method exists to enforce.** A dispatch NAMES a server and
    /// never defines one. Everything that comes back here was written in the
    /// owner's own global file; nothing a caller sent contributes a command, an
    /// argument or an environment variable. That is ADR 006 clause 1's answer to
    /// credentials and ADR 007 clause 5's answer to verdicts, given a third
    /// time — configuration that can define what runs is configuration that can
    /// run anything.
    ///
    /// Five refusals, and every one of them is loud rather than a silent
    /// omission, because the quiet failure is the dangerous one: a worker with
    /// fewer tools than were asked for looks exactly like a model choosing not
    /// to use them.
    private func resolvingToolServers(
        _ named: [ToolServerRequest], for backend: Descriptor, named name: String, row: String
    ) throws(Failure) -> [(name: String, server: ToolServer)] {
        // THE WORKER'S OWN VOICE, first and always, on every row that can
        // carry a server. Not opted into and not nameable: a dispatch that
        // lists it is told so, because a name that is silently already there
        // reads as a choice the caller made.
        var resolved: [(name: String, server: ToolServer)] = []
        if backend.takesToolServers {
            resolved.append((ToolServer.builtInWorkerName,
                             ToolServer.builtInWorker(at: CoworkExecutable.path())))
        }
        guard !named.isEmpty else { return resolved }
        guard backend.takesToolServers else {
            throw .refused(.toolServersNotDeclared(named: name, row: row))
        }
        for request in named {
            let server = request.name
            // The request's own shape first, and the NAME's refusal before the
            // environment's: a caller who mistyped a name has one thing wrong,
            // and being told about a key in an entry that was never going to
            // resolve sends them to the wrong line.
            switch request.notHonoured() {
            case .notOneServer:
                throw .refused(.toolServerUnknown(
                    named: server, declared: configuration.toolServers.keys.sorted()))
            case let .keyNotAdmitted(key, .protectedKey):
                throw .refused(.toolServerEnvironmentProtected(named: server, key: key))
            case let .keyNotAdmitted(key, .credentialShaped(instead)):
                throw .refused(.toolServerEnvironmentCarriesASecret(
                    named: server, key: key, instead: instead))
            case let .tooLarge(because):
                throw .refused(.toolServerEnvironmentTooLarge(named: server, because: because))
            case .none: break
            }
            guard !resolved.contains(where: { $0.name == server }) else {
                throw .refused(.toolServerNamedTwice(named: server))
            }
            guard let declared = configuration.toolServers[server] else {
                // Declared-but-unrunnable first, because "there is no such
                // server" would send the reader to fix the wrong line: the name
                // IS in their file, and the command it points at is what is
                // wrong with it.
                if let because = configuration.unrunnableToolServers[server] {
                    throw .refused(.toolServerUnrunnable(named: server, because: because))
                }
                throw .refused(.toolServerUnknown(
                    named: server, declared: configuration.toolServers.keys.sorted()))
            }
            // The declaration, pointed where this dispatch asked. Merged BEFORE
            // the carry check below, because it is the merged environment the
            // row has to be able to deliver: a declaration with none plus an
            // inline one is still an environment, and a row with nowhere to put
            // it must refuse rather than serve a server the caller's own values
            // never reached.
            let pointed = request.merged(over: declared)
            // An environment nothing can carry. Refused rather than delivered
            // empty: a server started without the variables it was declared with
            // fails inside the worker, where the failure reads as a broken tool
            // rather than as a row missing a key.
            guard pointed.environment.isEmpty || backend.carriesToolServerEnvironment else {
                throw .refused(.toolServerEnvironmentNotCarried(named: server, row: row))
            }
            resolved.append((server, pointed))
        }
        return resolved
    }

    /// Fill in WHICH provider's credential a provider-fronting row's dispatch
    /// is about, or refuse by name before any side effect.
    ///
    /// The provider is the first segment OF THE MODEL:
    /// `opencode/nvidia/nemotron` is the row `opencode` and the model
    /// `nvidia/nemotron`, exactly as every other model-aware row splits, and
    /// the provider is read out of the model rather than out of a third
    /// segment cowork invented. So the model still reaches `{model}` whole,
    /// which is what a harness like opencode actually wants.
    ///
    /// A row fronting nothing is handed back untouched, which is what makes
    /// this a no-op for every row that existed yesterday.
    private func frontingProvider(of row: Descriptor, named name: String,
                                  rowName: String,
                                  model: String?) throws(Failure) -> Descriptor {
        guard row.frontsProviders else { return row }
        // Rule 6. A bare dispatch has no provider to pick.
        guard let model, let split = ModelBackend(model) else {
            throw .refused(.providerRequired(named: name, fronted: row.frontedProviders))
        }
        guard row.frontedProviders.contains(split.provider) else {
            throw .refused(.providerNotFronted(named: name, row: rowName,
                                               provider: split.provider,
                                               fronted: row.frontedProviders))
        }
        // Guaranteed by the load-time membership check, so a miss here is
        // cowork's own bug rather than the file's — and it is still refused
        // rather than dispatched without the key it was supposed to carry.
        guard let provider = configuration.providers[split.provider] else {
            throw .refused(.unusableConfiguration(
                "cli.\(rowName) fronts \(split.provider), which is no longer a configured provider"))
        }
        return row.fronting(provider)
    }

    /// Resolve a CLI row's declared credential into the child environment, or
    /// refuse before any side effect.
    ///
    /// ADR 006 clause 9 for the process path. Mirrors the endpoint path's
    /// absence-vs-fault discrimination, and keeps the destination check ahead
    /// of any credential source interaction so a protected key cannot become a
    /// timing oracle for whether a secret exists.
    /// - Parameter model: the model this dispatch named, whole — `nil` for a
    ///   bare one. It is what SELECTS the credential on a provider-fronting
    ///   row, and it is a parameter rather than a second function so that no
    ///   caller can re-admit a credential without answering the question. The
    ///   three sites are a fresh dispatch, a follow-up and turn N+1 of a
    ///   conversation, and a fix that reached only the first would hand turn 2
    ///   of an opencode conversation no key at all.
    private func admittingCLICredential(
        into row: Descriptor,
        named name: String,
        rowName: String,
        model: String?
    ) throws(Failure) -> Descriptor {
        let backend = try frontingProvider(of: row, named: name,
                                           rowName: rowName, model: model)
        // The three steps live on `Descriptor` now, because a models listing
        // starts a process for a row too and two copies of this order is how
        // one of them comes to resolve a secret before checking where it is
        // going. What stays here is how THIS caller renders each answer.
        // A row declaring nothing is handed back untouched, which is what makes
        // this a no-op for every backend that has no secret.
        guard backend.credential != nil || backend.credentialEnvironmentKey != nil else {
            return backend
        }
        let environment: [String: String]
        switch backend.admittingCredential(from: credentials) {
        case let .declaring(admitted):
            environment = admitted
        case .halfDeclared:
            // A pair, never a half. Guessing a destination (or a source) is
            // how a secret lands under the wrong name, or never arrives while
            // the row looks configured.
            throw .refused(.unusableConfiguration(
                "cli.\(name) must declare credential and credential_env together"))
        case let .protectedDestination(destination):
            throw .refused(.unusableConfiguration(
                "cli.\(name) cannot place a credential in protected environment key \(destination)"))
        case let .faulted(reference, fault):
            throw .refused(.credentialSourceFaulted(
                named: name, reference: reference, fault: fault))
        case let .missing(reference):
            throw .refused(.credentialUnresolvable(named: name, reference: reference))
        }
        // The secret stays out of the DispatchRecord because the record never
        // sees this environment map (ADR 006 clause 4).
        //
        // EVERY FIELD, and the two that were missing were missing for a day.
        // This rebuild used to drop `executableIdentity` and `effortArguments`,
        // and was commented as a known gap because "nothing configured today
        // has both a credential and effort arguments". Then a row gained both,
        // and every dispatch naming an effort on it was refused as
        // `effort_not_declared` while `backend_list` — which reads the row
        // before this rebuild — said `effort: accepted`. Two tools disagreeing
        // about one row, and the caller's only way out was to bake the effort
        // into the row's static args, which is the pinning the whole effort
        // mechanism exists to remove.
        //
        // A rebuild that lists fields by hand loses the next one too. So this
        // copies the descriptor whole and changes the one thing it is here to
        // change: the environment, with the secret in it.
        return backend.replacingEnvironment(with: environment)
    }


    /// Judge a caller's teardown request, and answer with the declaration a
    /// record may be born with — or refuse it BY NAME, before any side effect.
    ///
    /// The order is pinned by the gate's tests: the provisioned-workspace rule
    /// first — both halves of the object require a directory that is cowork's
    /// to remove (ADR 027 clause 1) — then the command's shape, then the `on`
    /// vocabulary. `nil` in, `nil` out: an undeclared dispatch is the opt-out,
    /// not a shape to judge.
    private func judged(_ request: TeardownRequest?,
                        beside workspace: Workspace) throws(Failure) -> TeardownDeclaration? {
        guard let request else { return nil }
        guard case .provisioned = workspace else {
            throw .refused(.teardownNeedsProvisionedWorkspace)
        }
        // The command's shape: something to run, an image that resolves the
        // same wherever the hook is started from, bytes argv can carry, and a
        // workspace token that is its own element or is not there at all.
        guard let image = request.command.first else {
            throw .refused(.teardownCommandEmpty)
        }
        guard image.hasPrefix("/") else {
            throw .refused(.teardownExecutableNotAbsolute(argument: image))
        }
        guard !request.command.contains(where: { $0.contains("\u{0}") }),
              !(request.on ?? []).contains(where: { $0.contains("\u{0}") }) else {
            throw .refused(.unrepresentableArgument)
        }
        if let entangled = request.command.first(where: {
            $0.contains(Invocation.workspaceToken) && $0 != Invocation.workspaceToken
        }) {
            throw .refused(.teardownArgumentEntanglesWorkspace(argument: entangled))
        }
        // The `on` vocabulary: known terminal names only, each once, and
        // `succeeded` always among them — the set is widen-only and the
        // default is the floor (ADR 027 clause 4). The caller's raw words are
        // judged one by one so the refusal carries the exact offending word.
        guard let on = request.on else {
            return TeardownDeclaration(argv: request.command)
        }
        var endings: Set<DispatchState> = []
        for word in on {
            guard let state = DispatchState(rawValue: word) else {
                throw .refused(.teardownEndingUnknown(named: word))
            }
            guard state.isTerminal else {
                throw .refused(.teardownEndingNotTerminal(named: word))
            }
            guard endings.insert(state).inserted else {
                throw .refused(.teardownEndingDuplicated(named: word))
            }
        }
        guard endings.contains(.succeeded) else {
            throw .refused(.teardownEndingsMustIncludeSucceeded)
        }
        return TeardownDeclaration(argv: request.command, endings: endings)
    }

    /// Everything a dispatch does once its refusals are behind it: the grant,
    /// the rings, the record, the carrier, the authorisation and the worker.
    ///
    /// Its own method because `follow_up` reaches it too, by a completely
    /// different road — its refusals are about a predecessor rather than about a
    /// caller's arguments — and two copies of this would be two places for the
    /// ordering of a record, a carrier and a spawn to drift.
    private func launch(
        task: String,
        named name: String,
        with backend: Descriptor,
        workspace granted: ResolvedWorkspace?,
        driver: SessionDriver?,
        standing prose: String?,
        continuation: ContinuationEvidence?,
        resuming handle: String?,
        route: DispatchRoute,
        /// How hard this worker should think, when the caller named it. The
        /// model's twin, handed down the same way rather than re-derived: this
        /// is the layer that writes the record, and what it writes was decided
        /// once, above, by whoever knew.
        effort: String?,
        /// The tool servers this worker gets, already resolved from the names a
        /// caller gave to what the owner declared. Resolved above rather than
        /// here, on the rule the route and the effort keep: this is the layer
        /// that writes the record, and everything it writes was decided once, by
        /// whoever knew.
        toolServers: [(name: String, server: ToolServer)] = [],
        /// What the CALLER asked for, beside what that resolved to. The
        /// resolution is what the worker is handed; this is what the record
        /// keeps, and they are deliberately not the same thing — a resolved
        /// server carries the owner's command and his declared environment
        /// merged with the caller's, and writing that down would freeze a copy
        /// of his file into a record that must never be a second place a server
        /// is defined.
        requested: [ToolServerRequest] = [],
        id dispatchID: DispatchID? = nil,
        rollbackProvisioned provisioned: (root: WorkspaceRoot, workspace: ProvisionedWorkspace)? = nil,
        teardown: TeardownDeclaration? = nil,
        /// The template that composed this task, when one did. A resume never
        /// carries one: it continues a predecessor's context under a task the
        /// caller wrote, and inheriting the predecessor's role would name a
        /// template that composed a different dispatch's task.
        role: RoleProvenance? = nil,
        /// What the caller said this dispatch is for. Handed down rather than
        /// re-read, for the reason the route and the snapshot are: this is the
        /// layer that writes the record, and everything it writes was decided
        /// once, above, by whoever knew.
        intent: String? = nil,
        /// Human grouping labels, frozen with the durable record.
        tags: [String] = [],
        /// The mechanical observation made by the accepting cowork process.
        origin: DispatchOrigin?,
        /// How this worker is held, RESOLVED — the caller's answer, the row's,
        /// or the machine's, decided once above by whoever knew and handed down
        /// like the route and the snapshot. A follow-up takes the standing
        /// answer: it is a NEW dispatch, and inheriting a predecessor's
        /// detachment would be a lifecycle decision nobody made for it.
        attachment: WorkerAttachment = .attached
    ) async throws(Failure) -> DispatchID {
        // The grant is resolved by the CALLER and handed over here, because the
        // two callers refuse an unusable one under different names — a caller's
        // own path is `unusable workspace`, and a path inherited from a
        // predecessor is `follow_up.workspace_gone`, which is a different
        // question with a different answer.
        //
        // The grant holds a directory open from here, and this call is what
        // gives it up — on every way out, including the ones that never reach a
        // spawn. It cannot be released any earlier: `posix_spawn` reads the
        // descriptor as it runs and fails with `EBADF` on one already closed.
        // It must not be released any later either: a resident server that let
        // one directory go per dispatch runs out of descriptors and then
        // refuses every dispatch, for a reason nothing in the record explains.
        defer { granted?.directory?.close() }

        // Until spawn returns, the durable provisioning record proves there
        // cannot be a worker in this directory.  Roll back every pre-spawn
        // exit, regardless of whether the original cause was a refusal or a
        // cowork fault; rollback's own outcome must never replace that cause.
        var workerStarted = false
        defer {
            if !workerStarted, let provisioned {
                _ = provisioned.root.rollback(provisioned.workspace)
            }
        }

        // The rings, committed against the machine-wide bound BEFORE the record
        // is written and long before anything is spawned. A per-source bound
        // multiplied by an unbounded dispatch count is not a process bound
        // (round 5, finding 7), and a supervisor killed for memory erases every
        // volatile ring it is holding and interferes with every unrelated
        // dispatch it is watching.
        //
        // A dispatch that cannot be given its rings runs with capture
        // explicitly OFF and says so in its own record. Silently giving it a
        // smaller ring is the one answer forbidden: the caller would believe
        // they have a transcript coming and get a shorter one, with nothing
        // anywhere to say which.
        let ringBytes = configuration.retention.liveBytesPerSource
        let commitment = ringBytes * 2
        let capturing = liveMemory.admit(commitment)
        // Given back on every path out of here, including the ones that never
        // reach a spawn. A commitment nobody released is a machine that
        // gradually stops capturing anything.
        var holdingCommitment = capturing
        defer { if holdingCommitment { liveMemory.release(commitment) } }

        // Then the record, before the identifier is returned and before
        // anything is spawned. An identifier published on the strength of a
        // write that did not happen names a dispatch no reader can find
        // (ADR 016 clause 10), so the registry throws rather than answering.
        let id: DispatchID
        do {
            // The driver is FROZEN into the record at its birth, so a
            // configuration reload cannot change a live session's protocol
            // underneath it — the same discipline as the configuration
            // snapshot, one layer down. A second cowork asked about this
            // dispatch reads it off the record rather than out of its own file.
            id = try await registry.admit(
                DispatchRecord(id: dispatchID ?? makeDispatchID(), backend: name, task: task,
                               workspace: granted,
                               session: driver.map { LiveSession(driver: $0) },
                               capture: capturing ? .active
                                   : .disabled(reason: "resource_limit"),
                               // The prose and its size, from the birth of the
                               // record. Everything else about carrying it is
                               // an observation nobody has made yet.
                               standing: prose.map {
                                   StandingEvidence(prose: $0, requestedBytes: $0.utf8.count)
                               },
                               // Frozen at birth beside the driver, and for the
                               // same reason: a later process holding nothing
                               // but the file has to be able to say what issued
                               // this dispatch's handle.
                               continuation: continuation,
                               // And the route, frozen at birth for the same
                               // reason once more: re-splitting this record's
                               // `backend` afterwards is reconstruction, and
                               // reconstruction can disagree with what ran.
                               effort: effort,
                               // WHAT WAS ASKED FOR: names, and the overrides a
                               // caller supplied. Never the resolution — a
                               // record that carried commands, or the owner's
                               // own declared values, would be a second place a
                               // server could be defined, one edit away from
                               // being a place one could be REdefined.
                               toolServers: requested,
                               route: route,
                               // Whether COWORK created this directory, and the
                               // teardown the caller declared over it — both
                               // birth-frozen (ADR 027 clauses 1, 3 and 4). The
                               // union case was `.provisioned` exactly when a
                               // rollback pair was handed in, and a follow-up
                               // inherits a workspace, never a teardown.
                               provisioned: provisioned != nil,
                               teardown: teardown,
                               lineage: lineage,
                               // WHICH SNAPSHOT ADMITTED THIS, frozen here at
                               // admission (ADR 005 clause 8). Derived from the
                               // immutable snapshot this whole dispatch was
                               // built from, by the one derivation
                               // `capabilities` and `hands` already serve —
                               // asking again at read time would answer with
                               // whatever the file says later, which is the
                               // question nobody needs answered.
                               configurationSnapshotRevision:
                                   Capabilities.snapshotRevision(of: configuration),
                               // Frozen at birth beside the route and the
                               // snapshot: WHICH TEMPLATE composed this task
                               // (ADR 013 clause 6). A later reader holding
                               // nothing but the file can name it, and the
                               // digest is what makes that survive the file
                               // being edited or removed.
                               role: role,
                               // What the caller said this is for, frozen with
                               // everything else somebody chose. Never derived
                               // from the task: a label that changes whenever
                               // something re-reads the work is worse than no
                               // label for the one job it has.
                               intent: intent,
                               tags: tags,
                               origin: origin,
                               // How this worker is held, birth-frozen beside
                               // the driver and the route: the answer was
                               // resolved once, above, and only the record can
                               // say which for a process that was not there.
                               attachment: attachment,
                               // And, for a detached run only, the rules that
                               // judge it. An attached run judges through the
                               // guardian holding it, which is the better place
                               // — it dies with the run and so does the
                               // question. An adopted run has no such guardian,
                               // and reading the rule out of a later process's
                               // configuration would judge a worker by a file
                               // that may have changed or may not hold the row.
                               verdictRule: attachment == .detached
                                   ? backend.verdict : nil,
                               outputKind: attachment == .detached
                                   ? backend.output : nil,
                               // And the NAME of its credential, so the cowork
                               // that seals it — usually not this one — can
                               // resolve the same value and redact it. The
                               // reference, never the value: the record is
                               // read by every later cowork on this root.
                               credentialReference: attachment == .detached
                                   ? backend.credential?.configValue : nil),
                // How to mint a REPLACEMENT if that directory turns out to be
                // taken (ADR 021 clause 3). The same source the first one came
                // from, so a retry is another identifier of the same kind
                // rather than one from somewhere else.
                mintingWith: makeDispatchID)
        } catch {
            throw .fault(.persistence("\(error)"))
        }
        let liveDirectory = await registry.prepareLiveMirror(for: id)

        // The carrier, claimed before anything is authorised and long before
        // anything is spawned. A worker launched without the rules its caller
        // asked for would be working under rules nobody chose, so a carrier
        // cowork cannot claim ends the dispatch rather than starting one.
        var carrier: StandingEvidence.Claim?
        if let prose {
            switch await registry.claimStanding(id, prose: prose) {
            case let .claimed(claim):
                carrier = claim
            case let .refused(because):
                await registry.observedLaunchFailure(id, because: because)
                throw .fault(.standing(because))
            }
        }
        // Built here rather than at the launch below, because the argv is what
        // `standing.offered` is DERIVED from. Round 4's gap was exactly a build
        // that recorded the claim from the presence of a configuration key: the
        // only thing that settles whether a worker was told where its rules are
        // is the argument array cowork is about to launch.
        // The model comes off the ROUTE, which was decided once — at this
        // dispatch, or at the predecessor a follow-up read it back from. It is
        // never re-split out of `named`, because a name that happens to contain
        // a slash is not a model and a stored name re-split can disagree with
        // what ran.
        // The MCP config, claimed beside the standing carrier and on the same
        // rule: a worker launched without the tool servers its caller asked for
        // would be working with tools nobody chose, so a config cowork cannot
        // claim ends the dispatch rather than starting one.
        //
        // Only for a row that takes a FILE. A row served by repeated flags needs
        // no file, and writing one nothing would ever open is litter with a
        // lifetime.
        // THE TOKENS, filled into every owner-authored value that reaches the
        // worker, BEFORE the server file is written: the file is what a
        // config-file harness reads, so a token filled after it would be one
        // the worker never saw filled.
        let tokens = DispatchTokens.of(backend: name, row: route.row ?? name,
                                       effort: effort, workspace: granted?.canonicalPath)
        let toolServers = toolServers.map { ($0.name, tokens.fill($0.server)) }
        // THE FILE A FILE-READING HARNESS LOOKS FOR, written into the worker's
        // own directory — which is only ever a PROVISIONED one: the refusal for
        // a caller's workspace happened above, and a bare dispatch into a
        // caller's tree carries no file at all rather than one written there.
        if let file = backend.mcpFile, let format = backend.mcpFileFormat,
           !toolServers.isEmpty, let provisioned {
            switch await registry.claimToolServerFile(id, servers: toolServers, as: format,
                                                      at: file, in: provisioned.workspace.path) {
            case .claimed: break
            case let .refused(because):
                await registry.abandonStanding(id)
                await registry.observedLaunchFailure(id, because: because)
                throw .fault(.toolServerConfig(because))
            }
        }
        var toolServerConfig: String?
        if !toolServers.isEmpty, !backend.mcpArguments.isEmpty {
            switch await registry.claimToolServerConfig(id, servers: toolServers) {
            case let .claimed(path):
                toolServerConfig = path
            case let .refused(because):
                await registry.abandonStanding(id)
                await registry.observedLaunchFailure(id, because: because)
                throw .fault(.toolServerConfig(because))
            }
        }
        let invocation = Invocation.building(task, with: backend, in: granted,
                                             standingCarrier: carrier?.path, resuming: handle,
                                             model: route.model, effort: effort,
                                             toolServers: toolServers,
                                             toolServerConfig: toolServerConfig,
                                             tokens: tokens)
        if let prose, let carrier {
            let offered = invocation.arguments.contains { $0.contains(carrier.path) }
            let noted = await registry.noteStanding(
                id, StandingEvidence(prose: prose, requestedBytes: prose.utf8.count,
                                     claim: carrier,
                                     // Absent rather than guessed. A claim
                                     // about argv the argv does not bear out is
                                     // the false claim this slice exists to
                                     // prevent.
                                     carriage: offered ? .argv : nil))
            if case let .notCommitted(because) = noted {
                // Nothing launches over a carrier nobody wrote down: a file on
                // disk with no durable claim is an orphan no later station can
                // identify, and identifying it is the whole of what stops a
                // dead dispatch's rules being inherited as somebody's own.
                await registry.abandonStanding(id)
                await registry.observedLaunchFailure(id, because: because)
                throw .fault(.standing(because))
            }
        }

        // One door in, one dispatch wide (ADR 026 clauses 3 and 4). It is
        // removed by whichever path finishes with this worker rather than on the
        // way out of this call: the worker now outlives the call, and taking the
        // channel away underneath it would shut the door while it was still
        // being handed the key.
        // UNDER THE RECORDS STORE for a detached run, and in the system
        // temporary directory for every other one. A detached worker's
        // statement is read by a LATER cowork, which can neither guess a name
        // carrying this process's pid nor tell that directory apart from any
        // dead server's litter — see `DeclarationChannel.made(under:)`.
        let sinks = attachment == .detached
            ? await registry.detachedSinks(for: id,
                                           // EVERY delivery that rides on stdin,
                                           // not only the raw one. This read
                                           // `== .stdinRaw` until 2026-09-04,
                                           // so a claude row — stdin_json_stream_user
                                           // — got /dev/null detached and ran on
                                           // an empty brief, reporting success.
                                           carryingATask: backend.taskDelivery != .argv)
            : nil
        // A DETACHED RUN WITH NOWHERE TO LIVE IS REFUSED, never quietly run
        // attached. The record would say the worker outlives this process while
        // its pipes said otherwise, and the next cowork would go hunting
        // something that died with its parent — the same silent degradation the
        // spawn seam's own default refuses.
        if attachment == .detached, sinks == nil {
            await registry.observedLaunchFailure(
                id, because: "a detached worker needs a durable records root and this "
                    + "cowork has none")
            throw .fault(.spawn("a detached worker needs a durable records root"))
        }
        // THE JOURNAL IS NOT THE CHANNEL'S DIRECTORY, and it is asked for the
        // same way whichever of the two above this run gets. A declaration is
        // evidence for one run and goes with it; what the worker SAID and what
        // it ASKED is the dispatch's own record, read by the parent after the
        // ending — see `WorkerJournal`.
        let journal = await registry.workerJournal(for: id)
        let channel = sinks.flatMap {
            DeclarationChannel.made(under: $0.output.deletingLastPathComponent(),
                                    journal: journal)
        } ?? DeclarationChannel.made(journal: journal)

        let token: LaunchToken
        switch await registry.authorizeLaunch(id) {
        case let .proceed(authorised, _):
            token = authorised
        case .terminal:
            // An ending won before anything could be launched: a cancellation
            // that got in first, or a shutdown that will not supervise what it
            // cannot hold. The identifier still names a real record, so it is
            // handed back and the ending is read from `status` — refusing here
            // would deny a dispatch that demonstrably exists.
            channel?.remove()
            // Nothing is going to read the carrier, so it goes now rather than
            // waiting for a settlement this path never performs.
            await registry.settleStanding(id)
            return id
        case let .persistenceFault(because):
            // Nothing spawns on an authorisation nobody wrote down: a worker
            // running on one is work nothing can later account for.
            channel?.remove()
            await registry.settleStanding(id)
            throw .fault(.persistence(because))
        }

        // The initial task is turn 1, explicitly, and the driver carries it as
        // a frame like every later turn. So the invocation's own stdin is left
        // out of an interactive launch entirely: a task written raw and then
        // framed would be the message twice, and a task written raw alone would
        // be a frame the worker's parser cannot read.
        //
        // `resume-per-turn` takes NONE of this: its turn 1 is the row's
        // ordinary launch, task delivery and all, and it holds no pipe to frame
        // anything down. So its guardian is an ordinary one-shot guardian — the
        // stdin lifetime a `Conversation` decides is the one-shot lifetime, and
        // giving it a conversation would hold open a descriptor a worker that
        // slurps its task waits for ever on (the spike's finding C).
        let conversation = driver.flatMap { driver -> Guardian.Conversation? in
            guard driver == .coworkSessionV1, let channel else { return nil }
            return Guardian.Conversation(driver: driver,
                                         bounds: backend.session?.bounds ?? .unbounded,
                                         journal: channel.turnFile, token: channel.token,
                                         firstTurn: task)
        }
        let guardian = Guardian(invocation: invocation,
                                workspace: granted, bound: backend.bound, mark: id,
                                root: lineage.root, channel: channel, control: control, events: events(),
                                discovery: discovery,
                                conversation: conversation,
                                // The rule and the answer shape travel with the
                                // guardian so settlement judges THIS launch,
                                // not whatever configuration says later.
                                verdictRule: backend.verdict,
                                outputKind: backend.output,
                                // WHERE this run's handle is read from, taken
                                // off the evidence FROZEN a moment ago rather
                                // than off the descriptor again. The writer and
                                // the reader then key off one value: a capture
                                // that scanned for a field the record does not
                                // name would fill in a handle nobody would ever
                                // look for.
                                continuationField: continuation?.field,
                                // Zero is capture OFF, and it is the SAME zero
                                // the record already says out loud. A ring of
                                // no bytes accepts every byte and keeps none,
                                // so the count it reports is still true.
                                ringBytes: capturing ? ringBytes : 0,
                                liveDirectory: liveDirectory,
                                mirrorBytes: configuration.retention.liveMirrorBytesPerSource,
                                // What cowork resolved and placed in the child's
                                // environment a moment ago, travelling to the
                                // one place bytes come back in (ADR 006 clause
                                // 7). Taken off THIS descriptor, so a follow-up
                                // and a first dispatch each redact the value
                                // their own worker was handed.
                                redacting: .resolved(backend.resolvedCredential),
                                handOverBound: handOverBound,
                                // The one field that decides the whole
                                // difference. `nil` is every attached run, which
                                // is untouched.
                                detached: sinks)
        do {
            try await guardian.start()
        } catch {
            // A worker that never started still ended. Recording that is what
            // stops a record sitting at `launching` for ever, waiting for
            // something that will never come back to finish it.
            let ending = await registry.observedLaunchFailure(id, because: "\(error)")
            channel?.remove()
            if case let .persistenceFault(persistence) = ending {
                // Both failed. Neither is allowed to hide the other: the spawn
                // is what the caller asked about, and the unrecorded ending is
                // what will mislead them afterwards.
                throw .fault(.spawnAndCouldNotRecord(spawn: "\(error)", persistence: persistence))
            }
            throw .fault(.spawn("\(error)"))
        }
        workerStarted = true

        // Handed over the instant a worker exists, and BEFORE the registration.
        // Between authorising the launch and this line the registry could not
        // see the worker it had permitted: an ending claimed in that window
        // found no guardian and stopped nothing, and a shutdown walked straight
        // past a live dispatch — so cowork exited reporting a clean drain with
        // its worker still running. What remains of the window is
        // authorisation to spawn-return, where nothing has been reaped and
        // nothing written.
        await registry.attach(guardian, to: id)

        switch await registry.registerSpawn(id, token: token) {
        case .continue:
            // WHICH WORKER, written the instant the registration commits, for
            // EVERY run. Until 2026-09-03 this was written only for a detached
            // run, on the belief that an attached worker's identity had a
            // better home than a file — the live guardian holding it. The
            // guardian dies with its process and the worker does not: three
            // attached workers outlived a replaced cowork for an hour, and the
            // sweep that exists to stop such a worker found records naming
            // nobody. The pair is written for both, so a later cowork can find
            // and stop an attached orphan exactly as it adopts a detached one.
            //
            // A record whose spawn was witnessed too late to read a start time
            // records nothing rather than half a pair, and `noteWorker` says so.
            do {
                await registry.noteWorker(id, await guardian.recordedWorker,
                                          deadline: await guardian.deadlineUnixSeconds,
                                          // The secret the run's own statement
                                          // is sealed with. Without it an
                                          // adopted `declared_result` worker
                                          // would be judged by its exit code —
                                          // a worker that declared a failure
                                          // and exited zero settling as a
                                          // success.
                                          declarationToken: channel?.token)
            }
            break
        case let .terminateBecause(ending):
            // An ending won while the guardian was inside the spawn syscall, or
            // in the window before it. The spawn cannot be un-made, so the
            // registry carries the ending out on the guardian it now holds:
            // the worker is stopped and what that produced — containment,
            // transcript, EOF — is written down as this ending's evidence.
            await registry.carryOutStandingEnding(id, because: ending)
            channel?.remove()
            return id
        case let .containBecauseRegistrationFailed(why):
            // A process exists that cowork could not write down. The ending is
            // claimed BEFORE the signal (ADR 018 clause 7), so the exit cowork's
            // own kill produces cannot be published as the worker's failure —
            // and the registry does the killing, so its result reaches the
            // record rather than being discarded.
            await registry.observedLaunchFailure(id, because: why)
            channel?.remove()
            throw .fault(.spawn(why))
        }

        // Neither the ceiling nor the ending is waited for here, and that is the
        // point of this milestone. Both arrive long after this call has
        // answered, and holding the caller for either is what made `cancel`,
        // `wait` and a second concurrent dispatch unreachable.
        //
        // The ceiling is the registry's to hold rather than a bare task started
        // here. A task this dispatcher spawns is one nothing can call off, so
        // every worker that finishes early — which is nearly all of them —
        // would leave a long sleep behind it.
        //
        // The row's bound travels with the call. A row that declared none gets
        // no ceiling and no waiting task at all.
        await registry.beginSupervisingDeadline(of: id, within: backend.bound)
        // And the conversation, if there is one. Beside the ceiling rather than
        // inside it: they enforce different things, and the session's three
        // bounds have to go on being measured while the dispatch ceiling is
        // still nowhere near.
        // The bounds and the handle's field travel WITH the launch rather than
        // being looked up later, the same discipline the frozen driver keeps:
        // a configuration reload must not be able to move a live conversation's
        // deadlines, or tell it to read its handle out of a different field.
        await registry.beginSupervisingSession(
            of: id, bounds: backend.session?.bounds ?? .unbounded,
            continuationField: backend.continuationField)
        // AND THE WATCH FOR A QUESTION, for every dispatch and not only a
        // conversation's. A worker that calls `ask_parent` stops where it
        // stands with the record still saying `running`, so nothing else
        // started here would notice — and a parent waiting on it would sleep
        // through the one event that needs it. The row's bounds travel with the
        // launch for the same reason the session's do: only `input_wait_seconds`
        // is read from them, and only where the row declared one.
        await registry.beginWatchingForQuestions(
            of: id, bounds: backend.session?.bounds ?? .unbounded)
        // The run now outlives this call, so the commitment travels with it
        // rather than being given back on the way out of here.
        holdingCommitment = false
        let liveMemory = liveMemory
        Task {
            // The channel goes with the run, whichever way it ends. A statement
            // left behind is one a later dispatch could read as its own.
            defer { channel?.remove() }
            // And so does the ring, released once the run is genuinely over.
            // The rings are given up in the guardian's own relinquish, which
            // has happened by the time `settled()` answers — so what is
            // released here is the accounting for memory that has already gone.
            defer { if capturing { liveMemory.release(commitment) } }
            _ = await guardian.settled()
            guard let final = await guardian.completion else {
                // No child was ever reaped, so there is no ending to submit.
                // Whoever prevented the launch holds the ending already.
                return
            }
            // Submitted, never committed. What this exit MEANS is the registry's
            // to decide, and a worker cowork itself stopped has an ending
            // already standing for this to lose to (ADR 018 clauses 4 and 5).
            await registry.observed(id, exit: final.exit)
        }

        return id
    }

    // MARK: The tenth tool

    /// Start a NEW dispatch that ATTEMPTS to continue a finished one, using the
    /// real continuation handle its predecessor left behind and inheriting that
    /// dispatch's backend and workspace.
    ///
    /// **Whether it did continue is something cowork establishes afterwards,
    /// and says.** Nothing here claims a continuation: the pointer written at
    /// admission carries no claim, and the verdict comes from comparing the
    /// handle that came back with the one that was sent.
    ///
    /// The refusals, all of them before anything is launched — for an argv
    /// backend the SPAWN is the disclosure, and no later refusal takes it back:
    ///
    /// ```
    ///   an empty task                        the refusal every dispatch makes
    ///   unusable standing prose              likewise: empty, or over the
    ///                                        ceiling, refused not trimmed
    ///   a row with no standing mechanism     `cli.standing-not-wired`, when
    ///                                        this call supplied prose
    ///   a model dispatch                     one bounded request; it keeps no
    ///                                        provider continuation handle
    ///   the predecessor is not terminal      it has no handle to give yet
    ///   the predecessor is `blocked`         not a conversation to continue
    ///   the backend is not visible now       somebody's profile decision
    ///   no continuation handle recorded      nothing to send, and a guess is
    ///                                        not a handle
    ///   the fingerprint differs              the diff, unless acknowledged
    ///   the inherited workspace is gone      not the same work
    /// ```
    ///
    /// **Inherited**: the backend and the workspace. **Not inherited**: the
    /// task, which is the caller's new one, and `standing` prose, because rules
    /// that silently survived a dispatch boundary are rules nobody chose. The
    /// caller SUPPLIES standing prose here or does without it — ADR 025 clause 8
    /// names this tool beside `dispatch` and the role tools, under the name it
    /// had before [ADR 031](../../docs/adrs/adrs/031-name-the-conversation-tools-for-liveness.md)
    /// clause 2 renamed it.
    public func followUp(
        _ predecessor: String,
        task: String,
        standing: String? = nil,
        acknowledging acknowledgement: ContinuationTransition? = nil,
        /// What the NEW work is for. Never inherited from the predecessor: its
        /// label names its own work, and carrying it forward would put the old
        /// job's words on the new job for as long as the record lives.
        intent: String? = nil,
        /// Groups for the new worker. A resumed worker never inherits them:
        /// its grouping is a new choice, just as its title is.
        tags: [String] = []
    ) async throws(Failure) -> DispatchID {
        // The same two the ordinary dispatch makes, by the same route and in
        // the same order. A second spelling of "empty task" would be a second
        // thing for a caller to branch on for one fact.
        guard !task.contains("\u{0}"), !predecessor.contains("\u{0}") else {
            throw .refused(.unrepresentableArgument)
        }
        // BLANK IS NOT A TASK. A task of spaces reached a worker, which then
        // had nothing to do and no way to say so, and cowork recorded an
        // ordinary dispatch over it.
        guard UsableProse.judging(task) == .usable else {
            throw .refused(.emptyTask)
        }
        // And the label, by the same validator and in the same position as the
        // ordinary dispatch judges it.
        if let intent {
            switch UsableProse.judging(intent, ceiling: Self.intentCeiling) {
            case .usable: break
            case .blank: throw .refused(.emptyIntent)
            case let .oversized(bytes):
                throw .refused(.oversizedIntent(bytes: bytes, ceiling: Self.intentCeiling))
            }
        }
        // A fact about the PROSE ITSELF, so it is decided here — beside the
        // other argument-shape refusals and ahead of every side effect, exactly
        // where the ordinary dispatch decides it. Nothing about the predecessor,
        // the row or today's configuration can change the answer, and a build
        // that asked later would have read a record before refusing a call that
        // was never admissible.
        var prose: String?
        if let standing {
            do {
                prose = try StandingProse.admitting(standing)
            } catch {
                throw .refused(.standingUnusable(error))
            }
        }

        let id = DispatchID(value: predecessor)
        let held: DispatchRecord?
        do {
            held = try await registry.record(id)
        } catch {
            // The record is there and cowork cannot make sense of it. A fault
            // and not a refusal: the caller's request was fine.
            throw .fault(.persistence("\(error)"))
        }
        guard let record = held else {
            throw .refused(.noSuchPredecessor(predecessor))
        }

        // A fact about the predecessor's SHAPE, so it is decided first — before
        // its state, its handle or anything about today's configuration. READ
        // OFF THE RECORD rather than re-derived from its name: the route was
        // decided once, at the dispatch that ran, and re-splitting the stored
        // string is the reconstruction this whole field exists to stop.
        //
        // ```
        //   [cli."zen/big-pickle"] ran, and the user has since deleted it
        //         │
        //         ├─ re-split the name   →  [cli.zen], model `big-pickle`
        //         │                         a different backend, a model
        //         │                         nobody chose
        //         └─ read the route      →  exactCLI, and that row is gone
        //                                   refused, as an unavailable backend
        // ```
        let row: String
        let model: String?
        switch record.route {
        case .provider:
            throw .refused(.endpointHasNoContinuation(named: record.backend))
        case .exactCLI:
            (row, model) = (record.backend, nil)
        case let .modelCLI(named, chosen):
            (row, model) = (named, chosen)
        case .unrecorded:
            // Bytes from before routes were recorded, re-derived under the
            // PRE-SLICE grammar — which had two outcomes and could never
            // produce a model-CLI route, because no build that wrote such a
            // record had one.
            //
            // **And the transport is established by the BYTES, not by today's
            // file.** An endpoint dispatch stores no continuation
            // (`relayed`, below); the CLI launch path is the only writer of
            // one; and this call cannot proceed without one at all. So a legacy
            // record that reaches here HOLDING continuation evidence was a CLI
            // dispatch, whatever rows exist now — and a `[provider.*]` matching
            // its prefix is never eligible for it. That closes round 5's
            // temporal swap: a deleted exact row replaced by a same-named
            // provider cannot turn a stored worker into an HTTP request.
            if record.continuation == nil,
               configuration.backends[record.backend] == nil,
               configuration.unrunnableBackends[record.backend] == nil,
               let split = ModelBackend(record.backend),
               configuration.providers[split.provider] != nil {
                throw .refused(.endpointHasNoContinuation(named: record.backend))
            }
            (row, model) = (record.backend, nil)
        }

        guard record.state.isTerminal else {
            throw .refused(.predecessorNotTerminal(predecessor, state: record.state.rawValue))
        }
        guard record.state != .blocked else {
            throw .refused(.predecessorBlocked(predecessor))
        }
        // A predecessor cowork STOPPED — cancelled, or past its ceiling — is a
        // conversation to carry on from all the same (ADR 018 clause 3 as
        // amended 2026-09-04). The worker keeps its own side across the
        // interruption, so the handle it wrote still names a conversation it
        // can continue; what the caller is owed is to be TOLD its last turn may
        // be incomplete, and the tool's answer says so.
        // R1: a torn-down predecessor cannot be followed up. A follow-up
        // inherits the predecessor's workspace, and a provisioned dispatch
        // that declared a teardown and ended in its RECORDED set has a
        // directory that is gone or going — there is nothing left to inherit.
        // Every fact read here is birth- or terminal-frozen, so there is no
        // race with the reclaim and no filesystem consulted: the refusal is
        // the same whether or not the directory is gone yet. Ahead of the
        // handle and backend checks, because it is about the predecessor's
        // SHAPE and not about today's configuration.
        if record.provisioned, let declaration = record.teardown,
           declaration.endings.contains(record.state) {
            throw .refused(.predecessorTornDown(predecessor))
        }

        let visible: Set<String>?
        do {
            visible = try configuration.visibleCLIBackends()
        } catch {
            throw .refused(.unusableConfiguration("\(error)"))
        }
        let offered = configuration.backends.keys
            .filter { visible?.contains($0) ?? true }
            .sorted()
        // What this project may name now, for the route this record kept. A
        // model-CLI route is permitted by a `cli_models` grant and never by the
        // row's own — the same distinction `dispatch` draws, asked here so a
        // follow-up cannot reach a model a profile would refuse a fresh
        // dispatch to.
        let permitted: Bool
        do {
            if model == nil {
                permitted = visible?.contains(row) ?? true
            } else {
                permitted = try configuration.visibleCLIModels()?.contains(record.backend) ?? true
            }
        } catch {
            throw .refused(.unusableConfiguration("\(error)"))
        }
        // Configured AND visible. A row this project's profile masks is exactly
        // as unavailable to a follow-up as one that is not in the file at all,
        // and both are somebody's decision rather than follow_up's to overrule.
        //
        // The row comes off the ROUTE, and the refusal names what the record
        // KEPT: a caller who dispatched `zen/big-pickle` is told about
        // `zen/big-pickle`, not about a row name they never typed.
        guard var backend = configuration.backends[row], permitted else {
            throw .refused(.backendNotVisibleNow(named: record.backend, visible: offered))
        }
        // Same gate as a fresh dispatch: a follow-up reloads the row from
        // today's file, so the secret is resolved here rather than trusted out
        // of a predecessor, and a missing or protected destination still
        // refuses before anything is launched.
        backend = try admittingCLICredential(into: backend, named: record.backend,
                                             rowName: row, model: record.route.storedModel)
        // The same gate the ordinary dispatch makes, in the same position:
        // after the row is known and the credential admitted, and before any
        // side effect. ADR 025 clause 2 is the whole of it — a backend whose
        // declared mechanism cannot carry the supplied text refuses BY NAME
        // before the worker starts, because for an argv backend the spawn is
        // the disclosure and no later refusal takes it back. The row is read
        // from today's file, exactly as the credential above is: a mechanism
        // the predecessor's row declared is not one this row still has.
        if prose != nil, !backend.carriesStanding {
            throw .refused(.standingNotWired(named: record.backend))
        }

        // Read out of the transcript the predecessor already settled, through
        // the field IT froze — never through today's row, which may have been
        // told to read the handle from somewhere else entirely.
        guard let issuer = record.continuation,
              let handle = ContinuationHandle.read(issuer.field,
                                                   stored: record.continuationHandle,
                                                   from: record.output) else {
            throw .refused(.noContinuationHandle(predecessor, backend: record.backend))
        }

        // Derived from the same snapshot the launch will be built from, and
        // derived HERE rather than earlier: the fingerprint settles what no run
        // can, because a handle that would be sent to the wrong backend must
        // never be sent at all.
        let current = ContinuationFingerprint.measuring(
            record.backend, backend, committing: await registry.continuationCommitment())

        var acknowledged: ContinuationTransition?
        if issuer.fingerprint.value != current.value {
            // The transition this call would need approved. Comparing the whole
            // value is what binds all three parts at once: an acknowledgement
            // obtained for `A → B` names a predecessor and a pair of
            // fingerprints, so it cannot be sent before the refusal that
            // produced it, cannot be replayed against a dispatch another shape
            // issued, and stops meaning anything the moment the world moves to
            // `C`.
            let transition = ContinuationTransition(
                predecessor: predecessor,
                predecessorFingerprint: issuer.fingerprint.value,
                currentFingerprint: current.value)
            guard acknowledgement == transition else {
                throw .refused(.backendChanged(
                    predecessor: predecessor,
                    was: issuer.fingerprint.value, now: current.value,
                    differences: issuer.fingerprint.differences(to: current)))
            }
            acknowledged = transition
        }
        // An acknowledged change can leave a row that no longer declares the
        // mechanism at all: the caller approved the move and there is still
        // nowhere to put the handle. Refused by the name that says which half
        // is missing rather than launched with the flag and no handle in it.
        guard backend.carriesContinuation else {
            throw .refused(.noContinuationHandle(predecessor, backend: record.backend))
        }
        // AND THE SAME IS TRUE OF THE MODEL. The clause above was written for
        // the handle and the identical one for the model was never written, so
        // an acknowledged change walked past both refusals `dispatch` makes:
        //
        //   the row LOST model_args   →  Invocation's `!modelArguments.isEmpty`
        //                                is false, the model is DROPPED, and the
        //                                run is whatever the row was baked with
        //                                while the record says otherwise
        //   the row GAINED model_args →  launched with no model at all, and the
        //                                `{model}` token reaches the worker
        //                                verbatim — the measured bug refusal 1
        //                                exists for
        //
        // An acknowledgement says the caller approved a MOVE. Nobody authorised
        // cowork to answer as though a model it never passed had been honoured,
        // and that is not a permission the caller holds. Refused by the name a
        // fresh dispatch to the same row would use, so the row's author is sent
        // to the half of their row that is actually wrong.
        guard backend.takesModel == (model != nil) else {
            throw .refused(model == nil
                ? .modelRequired(named: row)
                : .modelNotDeclared(named: record.backend, row: row))
        }

        // The workspace is INHERITED, because a continuation into a different
        // directory is a different piece of work wearing the same handle. It is
        // re-resolved rather than trusted: a record stores a name and two
        // numbers, and no run of cowork can reopen another's descriptor.
        let inherited: Workspace = record.workspace
            .map { .granted(path: $0.path) } ?? .unconfined
        let granted: ResolvedWorkspace?
        do {
            granted = try workspaces.resolve(inherited)
        } catch {
            throw .refused(.inheritedWorkspaceGone(path: record.workspace?.path ?? "",
                                                   because: "\(error)"))
        }

        // An acknowledgement permits a LAUNCH and cannot earn a witness. The
        // equality it bought was measured against one issuer's shape, so when a
        // different shape hands the same string back, that says only that the
        // new shape returned a string. The caller authorised an attempt, which
        // is theirs to authorise; nobody authorised cowork to state something it
        // had not established, and nobody can.
        //
        // And the forfeit travels with the handle, for ever. It is read off the
        // PREDECESSOR's evidence rather than recomputed here, which is what
        // makes it survive a fingerprint that then sits still: stability of an
        // unproven issuer is not proof, and a chain laundered once stays
        // laundered.
        let witness: ContinuationWitness =
            acknowledged == nil && issuer.witness == .proven ? .proven : .unproven

        return try await launch(
            task: task, named: record.backend, with: backend, workspace: granted,
            // One-shot. A conversation is a different mechanism with a different
            // driver, and clause 8 puts interactive out of this bite entirely.
            driver: nil,
            // Not inherited, and the caller supplied it again or omitted it.
            // `prose` is this call's own argument, admitted at the top beside
            // the empty-task refusal — never anything read off the predecessor.
            standing: prose,
            continuation: ContinuationEvidence(
                fingerprint: current,
                attempt: ContinuationEvidence.Attempt(predecessor: predecessor,
                                                      handleSent: handle,
                                                      acknowledged: acknowledged),
                witness: witness),
            resuming: handle,
            // THE SAME ROUTE the predecessor took, carried forward whole. It is
            // re-derived from the record and never from today's default, and
            // the successor keeps it so the conversation stays followable
            // without anybody re-splitting a name again.
            route: record.route == .unrecorded ? .exactCLI : record.route,
            // INHERITED, unlike the standing prose one line above, and the
            // difference is what each one is. Prose is something a caller says
            // to this worker; effort is part of how the predecessor was run, so
            // a continuation that quietly dropped it would think less hard than
            // the run it continues while reporting itself a continuation.
            effort: record.effort,
            // INHERITED for the reason the effort is, and re-resolved rather
            // than trusted: a record stores NAMES, and what each name means is
            // whatever the owner's file says NOW. A predecessor's tools carried
            // forward as a frozen command would be a second definition of a
            // server, ageing where nobody could see it.
            //
            // So the resolution can refuse, and it should: a follow-up onto a
            // row that no longer takes tool servers, or naming one the owner has
            // since deleted, is refused by the same name a fresh dispatch would
            // meet rather than launched quietly without them.
            toolServers: try resolvingToolServers(record.toolServers, for: backend,
                                                  named: record.backend, row: row),
            // Handed down whole, overrides included: the successor is doing the
            // predecessor's work, and a project quietly lost between one
            // dispatch and its follow-up is exactly the silent omission this
            // feature refuses everywhere else.
            requested: record.toolServers,
            // WHAT THE NEW WORK IS FOR, handed down. It was validated at the
            // top of this call and then never passed on, so every dispatch
            // `resume` minted was sealed with `intent: null` however carefully
            // its caller had labelled it — measured on three records, one of
            // which is the compatibility fixture in the test suite. Never
            // inherited from the predecessor: this is the caller's own argument.
            intent: intent,
            tags: tags,
            origin: observedOrigin())
    }

    // MARK: A model, which is relayed rather than spawned

    /// One `provider/model` dispatch: the refusals that happen before anything
    /// travels, and then exactly one request.
    ///
    /// The refusals are in this order, and the ORDER is the point rather than
    /// the membership:
    ///
    /// ```
    ///   1  a model this project's profile does not make visible
    ///   2  a conversation, which clause 8 puts out of this bite
    ///   3  a workspace, which a dispatch that starts nothing cannot honour
    ///   4  a dialect this build does not relay
    ///   5  a credential reference that does not resolve
    /// ```
    ///
    /// The credential is LAST and is resolved exactly once. Refusing on it
    /// earlier would tell a project that may not even name this model which
    /// variable its owner forgot to set; resolving it again later would make
    /// the gate a caller was refused by and the secret the wire carried two
    /// different questions wearing one answer.
    private func relayed(
        task: String, named name: String, model: ModelBackend, to provider: Provider,
        workspace: Workspace, interactive: Bool, standing prose: String?,
        besides offered: [String], role: RoleProvenance?, intent: String?, tags: [String],
        origin: DispatchOrigin?
    ) async throws(Failure) -> DispatchID {
        let nameable: Set<String>?
        do {
            nameable = try configuration.visibleModels()
        } catch {
            throw .refused(.unusableConfiguration("\(error)"))
        }
        if let nameable, !nameable.contains(name) {
            throw .refused(.maskedBackend(named: name, visible: (offered + nameable).sorted()))
        }
        guard !interactive else {
            throw .refused(.interactiveNotRelayed(named: name))
        }
        guard case .unconfined = workspace else {
            throw .refused(.workspaceMeansNothingToAModel(named: name))
        }
        guard provider.dialect == .openAICompatible else {
            throw .refused(.dialectNotRelayed(
                named: name, declared: provider.dialect.rawValue,
                relayed: Provider.Dialect.openAICompatible.rawValue))
        }
        let credential: String?
        do {
            credential = try provider.resolvedCredential(from: credentials)
        } catch {
            switch error {
            case let .credentialMissing(reference):
                throw .refused(.credentialUnresolvable(named: name, reference: reference))
            case let .credentialUnusable(reference, fault):
                throw .refused(.credentialSourceFaulted(named: name, reference: reference,
                                                        fault: fault))
            }
        }

        // Built in memory, which discloses nothing: the enforceable line is
        // before any network task can transmit the body, and that is the relay
        // below. A base URL and a chat path that do not make a URL are
        // configuration this build cannot act on, and saying so is better than
        // a dispatch that mysteriously failed.
        let request: URLRequest
        // UNBOUNDED, and it is a statement rather than an oversight. A provider
        // row cannot declare a ceiling — `timeout_seconds` is a `[cli.<name>]`
        // key and `providerKeys` closes the provider table to four names — so
        // there is no ceiling for an endpoint dispatch to be given, and cowork
        // inventing one would be the very default this build removed, wearing a
        // different name. A model that thinks for an hour is thinking.
        switch EndpointRelay.request(to: provider, model: model.model, task: task,
                                     standing: prose,
                                     credential: credential, bound: .unbounded) {
        case let .request(built): request = built
        case let .unbuildable(why): throw .refused(.unusableConfiguration(why))
        }

        // The rings, committed against the machine-wide bound before the record
        // is written and before anything is sent, exactly as a CLI dispatch
        // commits them. A response is bytes arriving into memory like any
        // other, and a dispatch that cannot be given its rings runs with
        // capture explicitly off and says so in its own record.
        let ringBytes = configuration.retention.liveBytesPerSource
        let commitment = ringBytes * 2
        let capturing = liveMemory.admit(commitment)
        var holdingCommitment = capturing
        defer { if holdingCommitment { liveMemory.release(commitment) } }

        let id: DispatchID
        do {
            // `workspace: nil`, and it is a statement rather than an omission:
            // no directory action was applied because there is nothing here to
            // apply one to. A path echoed back would claim a worker was placed
            // somewhere, and none was.
            id = try await registry.admit(
                DispatchRecord(id: makeDispatchID(), backend: name, task: task, workspace: nil,
                               capture: capturing ? .active
                                   : .disabled(reason: "resource_limit"),
                               // No claim and no carrier: there is no worker to
                               // hand a path to, so a file here would be prose
                               // left on disk for nobody. The carriage is
                               // `request` from the start, because the request
                               // is BUILT by here and cowork knows exactly what
                               // it put in it.
                               standing: prose.map {
                                   StandingEvidence(prose: $0, requestedBytes: $0.utf8.count,
                                                    carriage: .request)
                               },
                               // Written down as the endpoint it is, so a later
                               // process holding nothing but the file never has
                               // to ask today's configuration which transport
                               // ran — the question round 5 showed today's
                               // configuration cannot honestly answer.
                               route: .provider(name: model.provider, model: model.model),
                               lineage: lineage,
                               // The same freeze an endpoint dispatch is
                               // entitled to. A record that could not say what
                               // admitted it is one no later reader can explain
                               // (ADR 005 clause 8), and which transport ran
                               // changes nothing about that.
                               configurationSnapshotRevision:
                                   Capabilities.snapshotRevision(of: configuration),
                               // Frozen at birth like everything else here: the
                               // template that composed this task, so a settled
                               // record can say so without the file still being
                               // there or still saying what it said.
                               role: role,
                               // What the caller said this is for, frozen with
                               // everything else somebody chose. Never derived
                               // from the task: a label that changes whenever
                               // something re-reads the work is worse than no
                               // label for the one job it has.
                               intent: intent,
                               tags: tags,
                               origin: origin),
                mintingWith: makeDispatchID)
        } catch {
            throw .fault(.persistence("\(error)"))
        }

        let token: LaunchToken
        switch await registry.authorizeLaunch(id) {
        case let .proceed(authorised, _):
            token = authorised
        case .terminal:
            // An ending won before anything could be sent — a cancellation that
            // got in first, or a shutdown that will not supervise what it
            // cannot hold. Nothing travels, which is the promise worth keeping:
            // for a relay the request IS the disclosure, exactly as the spawn is
            // for an argv backend.
            return id
        case let .persistenceFault(because):
            throw .fault(.persistence(because))
        }

        // Constructing it sends it, so the record says `launching` by here and
        // `running` a moment below. That is ADR 018 clause 14's ordering and
        // not a copy of it: the task is delivered BY the request, so the window
        // between authorising one and knowing it went out is a state of its own.
        // The value cowork resolved a few lines up and put in the request's own
        // Authorization header, travelling to the rings that will hold whatever
        // comes back (ADR 006 clause 7). This path still resolves elsewhere
        // and freezes elsewhere than the process path; it no longer redacts
        // elsewhere — CredentialRedaction.resolved is the one construction
        // site, so a fix there is a fix here.
        let relay = EndpointRelay(sending: request, retaining: capturing ? ringBytes : 0,
                                  redacting: .resolved(credential))
        await registry.attach(relay, to: id)

        switch await registry.registerSpawn(id, token: token) {
        case .continue:
            break
        case let .terminateBecause(ending):
            // An ending won while the request was going out. It cannot be
            // un-sent, so the ending stands and the registry carries it out on
            // the relay it now holds — whatever arrives is still this
            // dispatch's transcript.
            await registry.carryOutStandingEnding(id, because: ending)
            return id
        case let .containBecauseRegistrationFailed(why):
            // A request is on the wire that cowork could not write down. The
            // ending is claimed first, so nothing the receive produces can be
            // published as this dispatch's own outcome.
            await registry.abandonRelay(id, because: why)
            throw .fault(.persistence(why))
        }

        // The same bound the request went out under, so nothing waits out a
        // ceiling the wire was never given. Unbounded today for every endpoint
        // dispatch, which means no waiting task is started at all.
        await registry.beginSupervisingDeadline(of: id, within: .unbounded)
        holdingCommitment = false
        let liveMemory = liveMemory
        Task {
            // The ring accounting is given back once the receive is genuinely
            // over, on the same boundary the guardian's is.
            defer { if capturing { liveMemory.release(commitment) } }
            let outcome = await relay.settled()
            // Submitted, never committed. What this response MEANS is the
            // registry's to decide, and a dispatch cowork itself stopped has an
            // ending already standing for this to lose to.
            await registry.observed(id, endpoint: outcome)
        }
        return id
    }
}

/// A backend named as `provider/model`, taken apart.
///
/// The provider is the HOST and never part of the name the model knows itself
/// by, so the two are kept apart from the moment the name is read rather than
/// re-split wherever one of them is needed. Split once, so a model whose own
/// name carries a slash stays whole.
struct ModelBackend: Equatable, Sendable {
    let provider: String
    let model: String

    init?(_ name: String) {
        let parts = name.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        provider = String(parts[0])
        model = String(parts[1])
    }
}

// MARK: One turn of a process-per-turn conversation

/// Launching turn N+1 of a `resume-per-turn` conversation.
///
/// It lives on the dispatcher and not in the registry because every rule about
/// starting a worker lives here — which row runs, which credential it is handed,
/// which directory it is granted, which bytes are redacted out of what it says.
/// The registry is the authority over a dispatch's ENDINGS and it stays that;
/// what it gains is the ability to ask for a turn, not the ability to build one.
///
/// What a turn is NOT is a new dispatch. `resume` mints a fresh identifier, a
/// fresh record and a fresh lineage, because a follow-up continues a dispatch
/// that is over. A turn continues one that is still going: same identifier,
/// same record, same workspace, one more process.
extension Dispatcher: SessionTurnLauncher {

    public func launchTurn(_ id: DispatchID, resuming handle: String,
                           carrying message: String) async -> SessionTurnLaunch {
        let held: DispatchRecord?
        do {
            held = try await registry.record(id)
        } catch {
            return .failed("the dispatch record could not be read: \(error)")
        }
        guard let record = held else { return .failed("the dispatch record has gone") }

        // The row is reloaded from TODAY'S configuration and its credential
        // re-admitted, exactly as `resume` does and for the same reason: a
        // secret is resolved at each launch rather than carried out of a
        // predecessor, and a row that has since become unrunnable refuses here
        // rather than being run from a snapshot nobody would recognise.
        //
        // BY THE ROW, never by the backend id. A model-aware dispatch is named
        // `row/model`, and the record's `backend` is that whole id — which is
        // not a key in the configuration and never was. Looking it up whole
        // ended every conversation on a model-aware row at its second turn with
        // "no longer a configured backend", while the row sat in the file
        // unchanged. Measured 2026-09-03. The route split the id once, at
        // dispatch, and is what a later turn reads it back from.
        var backend: Descriptor
        let rowName = record.route.row ?? record.backend
        do {
            guard let row = configuration.backends[rowName] else {
                return .failed("\(rowName) is no longer a configured backend")
            }
            backend = try admittingCLICredential(into: row, named: record.backend,
                                                 rowName: rowName,
                                                 model: record.route.storedModel)
        } catch {
            return .failed("\(record.backend) cannot be launched now: \(error)")
        }
        guard backend.carriesContinuation else {
            return .failed("\(record.backend) no longer declares continuation_field "
                + "and resume_args, so there is nowhere to put the handle")
        }

        // The workspace is RE-RESOLVED and never reused. `launch` hands its
        // grant over and closes the directory on every way out, so turn 1's
        // descriptor is long gone by here — and `posix_spawn` reads the
        // descriptor as it runs, so a closed one is `EBADF` rather than a
        // dispatch in the wrong place.
        let granted: ResolvedWorkspace?
        do {
            granted = try workspaces.resolve(
                record.workspace.map { .granted(path: $0.path) } ?? .unconfined)
        } catch {
            return .failed("the workspace this conversation was granted is gone: \(error)")
        }
        defer { granted?.directory?.close() }

        let ringBytes = configuration.retention.liveBytesPerSource
        let commitment = ringBytes * 2
        let capturing = liveMemory.admit(commitment)
        var holdingCommitment = capturing
        defer { if holdingCommitment { liveMemory.release(commitment) } }

        // A FRESH channel per turn, removed with the turn. Reusing turn 1's
        // would let a statement it wrote be read again as this turn's, which is
        // the stale-declaration hazard one door along from the stale turn
        // result the record's own turn identity exists to reject.
        //
        // THE JOURNAL IS THE CONVERSATION'S AND NOT THE TURN'S, so it is the
        // one thing here that is deliberately NOT fresh. What the worker said
        // on turn 1 is still what this dispatch's worker said, and a parent
        // reading a five-turn session must not be shown only the fifth turn's
        // chatter. The freshness argument above is about a STATEMENT that
        // decides a verdict; nothing in the journal decides anything.
        //
        // AND THE SECRET GOES WITH THE JOURNAL, not with the turn. Every entry
        // in the journal now carries the token it was written under, and the
        // parent believes only entries carrying the token its own RECORD names
        // — which is the one written at the first launch. A turn that minted
        // its own would have every word it said filtered out as a stranger's
        // and every question it asked invisible to the watcher, which is the
        // deadlock the seal sits beside arriving through the session door. The
        // fresh DIRECTORY is what keeps turn 1's statement from being read as
        // this turn's; the token was never doing that work.
        let channel = DeclarationChannel.made(journal: await registry.workerJournal(for: id),
                                              token: record.declarationToken)
        let liveDirectory = await registry.prepareLiveMirror(for: id)

        // The tool servers this conversation was started with, re-resolved
        // against today's file for the reason a resume re-resolves them: a
        // record stores NAMES, and what a name means is whatever the owner's
        // configuration says now. The config file itself is claimed once for the
        // whole dispatch, so every turn is handed the same path.
        let turnToolServers: [(name: String, server: ToolServer)]
        do {
            turnToolServers = try resolvingToolServers(
                record.toolServers, for: backend, named: record.backend, row: rowName)
        } catch {
            return .failed("the tool servers this conversation was given cannot be "
                + "carried now: \(error.message)")
        }
        let turnTokens = DispatchTokens.of(backend: record.backend, row: rowName,
                                           effort: record.effort, workspace: granted?.canonicalPath)
        let filledTurnServers = turnToolServers.map { ($0.name, turnTokens.fill($0.server)) }
        var turnToolServerConfig: String?
        if !filledTurnServers.isEmpty, !backend.mcpArguments.isEmpty {
            switch await registry.claimToolServerConfig(id, servers: filledTurnServers) {
            case let .claimed(path): turnToolServerConfig = path
            case let .refused(because):
                return .failed("the MCP config could not be written: \(because)")
            }
        }
        let invocation = Invocation.building(message, with: backend, in: granted,
                                             standingCarrier: nil, resuming: handle,
                                             model: record.route.model,
                                             // Inherited, as a resume inherits it: a
                                             // later turn that quietly ran at the
                                             // harness default would think less hard
                                             // than the turn it continues.
                                             effort: record.effort,
                                             toolServers: filledTurnServers,
                                             toolServerConfig: turnToolServerConfig,
                                             tokens: turnTokens)
        let guardian = Guardian(invocation: invocation,
                                workspace: granted, bound: backend.bound, mark: id,
                                root: lineage.root, channel: channel,
                                control: control, events: events(),
                                discovery: discovery,
                                // No conversation: this worker holds no pipe and
                                // reads no frames. Its stdin is a one-shot's,
                                // which is what lets a row that slurps its task
                                // reach EOF and start at all.
                                conversation: nil,
                                verdictRule: backend.verdict,
                                outputKind: backend.output,
                                ringBytes: capturing ? ringBytes : 0,
                                liveDirectory: liveDirectory,
                                mirrorBytes: configuration.retention.liveMirrorBytesPerSource,
                                redacting: .resolved(backend.resolvedCredential),
                                handOverBound: handOverBound)
        do {
            try await guardian.start()
        } catch {
            channel?.remove()
            return .failed("the turn could not be started: \(error)")
        }
        // Handed over the instant a worker exists, exactly as a first launch
        // does it: between the spawn and this line the registry cannot see the
        // process it is answerable for, and a shutdown in that window would walk
        // past a live worker.
        await registry.attach(guardian, to: id)
        holdingCommitment = false
        let liveMemory = liveMemory
        Task {
            defer { channel?.remove() }
            defer { if capturing { liveMemory.release(commitment) } }
            _ = await guardian.settled()
            guard let final = await guardian.completion else { return }
            // The same door a first launch submits through. What this exit
            // MEANS is the registry's to decide — and for a conversation still
            // going, what it means is a turn boundary rather than an ending.
            await registry.observed(id, exit: final.exit)
        }
        return .launched(deliveredAtExec: backend.taskDelivery == .argv)
    }
}
