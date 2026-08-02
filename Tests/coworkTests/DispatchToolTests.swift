import Testing

/// The contract of `dispatch(task, backend, workspace, interactive?) -> id` at
/// dispatch time — everything that must hold between the call arriving and the
/// worker existing. Drawn from ADR 016 (tool contract), 021 (durability), 012
/// (profile visibility), 014 (workspace grant), 007 (argv is data), 006
/// (explicit environments and credentials), 025 (standing instructions), 027
/// (provisioned worktrees) and 015 (lineage), plus the scars recorded in the
/// pre-reset matrix (084142f^). What happens after the worker exists — the
/// lifecycle, endings, and the other nine tools — is other suites' contract.
/// Names only; each body is written when its behaviour is.
@Suite struct DispatchToolTests {

    // MARK: The identifier and the acknowledgement — ADR 016.2/.3/.10, ADR 021

    @Test func `dispatch starts work against the named visible backend and returns an identifier`() {}

    @Test func `the identifier is minted by cowork and never supplied by the caller`() {}

    @Test func `no two dispatches ever share an identifier`() {}

    @Test func `many dispatches at once all start, and each gets its own identifier`() {}

    @Test func `the work runs on after the identifier is returned, not inline in the call`() {}

    @Test func `the durable record exists before the identifier is returned and before anything is spawned`() {}

    @Test func `a persistence fault is returned as a fault, never as an acknowledgement`() {}

    // MARK: Refusals happen before side effects — ADR 016.4, 012.3, 014.1, 025.2, 027

    @Test(arguments: [
        "the task is empty, and the refusal names an empty task failure",
        "the named backend is not configured anywhere",
        "the backend exists but the project's profile selection masks it",
        "interactive is asked of a backend that cannot message",
        "the workspace argument is omitted rather than explicitly null",
        "standing instructions are supplied and the backend's mechanism cannot carry them",
        "a directory already exists where a worktree would be provisioned",
        "the task contains a NUL byte that argv cannot carry",
        "the backend name contains a NUL byte that argv cannot carry",
    ])
    func `an unsupported dispatch is refused by name before any side effect`(when refusal: String) {}

    @Test func `a refused dispatch leaves nothing behind: no record, no directory, no process`() {}

    // MARK: The workspace grant — ADR 014

    @Test func `the workspace grant becomes the worker's working directory`() {}

    @Test func `an unusable workspace grant ends the dispatch before the worker sees the task`() {}

    @Test func `a null workspace is recorded as unconfined, never silently defaulted`() {}

    @Test func `the grant is observable: the dispatch reports the canonical path or null`() {}

    @Test func `a workspace swapped between resolution and launch is caught, not trusted`() {}

    // MARK: The task is data — ADR 007.3, scars in the pre-reset matrix

    @Test func `a hostile task is one argument and never a command, a flag, or an extra argument`() {}

    @Test func `a task only partly delivered never reports success`() {}

    @Test func `a task too large for a worker that is not reading fails that dispatch and nothing else`() {}

    // MARK: What the child is born with — ADR 006, ADR 022, pre-reset scars

    @Test func `the child is born holding exactly the declared handles and no inherited signal mask`() {}

    @Test func `the worker's environment is constructed explicitly, never inherited wholesale`() {}

    @Test func `a missing credential stops the dispatch before the task is disclosed`() {}

    // MARK: Standing instructions — ADR 025

    @Test func `standing instructions reach the worker verbatim`() {}

    // MARK: Provisioned worktrees — ADR 027

    @Test func `a requested worktree is provisioned fresh before the worker starts`() {}

    @Test func `a provisioned workspace belongs to exactly one dispatch and is never reused`() {}

    // MARK: The two transports — ADR 003, 008, 009

    @Test func `a dispatch against a provider-model endpoint starts a relay, with no local agent process`() {}

    // MARK: The configuration snapshot — ADR 005

    @Test func `a dispatch is served from the immutable snapshot, not the configuration file as it is now`() {}

    // MARK: The station owns the dispatch — ADR 029, ADR 021

    @Test func `an accepted dispatch outlives the caller that started it`() {}

    @Test func `a record whose process never came to exist is settled honestly at reconciliation`() {}

    // MARK: Lineage — ADR 015

    @Test func `a dispatch records the orchestrator that started it, and a nested child keeps the original root`() {}

    @Test func `caller-supplied attribution cannot alter lineage`() {}
}
