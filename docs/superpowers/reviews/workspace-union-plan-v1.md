# Plan — collapse `workspace` + `provision` into one three-branch union

Frame, decided by the user 2026-08-10: `dispatch`'s `workspace` becomes a
`oneOf` — `null` (no directory action) · the enum string `"provisioned"`
(cowork makes a fresh directory under its own root, exactly `provision: true`
today) · an absolute path, schema `pattern: "^/"`. The `provision` boolean is
DELETED from the tool schema and the Dispatcher API, no shim — v2's only
caller population is us. Branches are disjoint by construction (`"provisioned"`
does not start with `/`), which deletes the mutually-exclusive-params refusal
because the contradiction is unrepresentable. Behaviour otherwise unchanged:
same provisioning, rollback, records, sweep, journeys' meaning.

## Mechanics

1. **`Workspace` enum** (Sources/CoworkKit/Workspace.swift) gains
   `case provisioned`. It is consumed inside `Dispatcher.dispatch` before
   resolution and must never reach `Workspaces.resolve` or a record. Records
   are untouched: they store the RESOLVED absolute path plus the provisioned
   id, never the enum — confirmed by reading `DispatchRecord` (holds
   `ResolvedWorkspace?`) and the follow_up inheritance path (rebuilds
   `.granted`/`.unconfined` from the record; a provisioned dispatch's record
   carries an absolute path, so inheritance is unchanged).

2. **Tool boundary** (Sources/Cowork/main.swift, dispatch decode ~754):
   `.null` → `.unconfined` · `.string("provisioned")` → `.provisioned` ·
   `.string` starting `/` → `.granted(path:)` · any other string → a refusal
   naming the three branches. This refusal REPLACES the old caller-named+
   provision refusal as the guard of the same ownership line. `provision`
   leaves the schema, the `declared` set, and the error prose. `workspace`
   stays REQUIRED (ADR 016 clause 2 — null must be asked for).

3. **`Dispatcher.dispatch`** drops `provision: Bool`; the provisioning branch
   (~585) keys on `case .provisioned`; the refusal at ~432 ("provision chooses
   cowork's workspace; do not also name one") is deleted as unrepresentable.
   `relayed()` drops `provision`; its existing `guard case .unconfined`
   already refuses `.provisioned` with `workspaceMeansNothingToAModel` —
   endpoint behaviour preserved for free.

4. **`list`** keeps its own three-shape workspace filter (omitted = any,
   null = records with no workspace, string = exact path). Judged coherent:
   one key, three JSON shapes, no boolean pair — no mutual-exclusion smell.
   `list workspace: "provisioned"` matches nothing because records store
   resolved absolute paths; that is request-domain vs records-domain, not
   incoherence. No filtering scope added.

## Deliberate behaviour deltas (measured, not assumed)

- Today a RELATIVE workspace string is accepted at the tool boundary and
  `FileSystemWorkspaces.resolve` resolves it against cowork's own cwd via
  `URL(fileURLWithPath:)`. Under the union it is refused. This is the frame's
  stated refusal and closes an accident (a grant relative to wherever the
  server happens to be running).
- Today `~/x` is expanded by `resolve` (`expandingTildeInPath`). Under the
  union it is refused — `~` does not match `^/`. Named as a consequence, not
  hidden: callers write the absolute path.

## Test moves (red set)

- Five wiring tests in Tests/CoworkKitTests/DispatcherTests.swift switch
  `workspace: .unconfined, provision: true` → `workspace: .provisioned`
  (occupied-name, fresh-before-spawn, status-projects-path, never-two,
  rollback-without-hiding-cause), and `provision: false leaves a null
  workspace unchanged` becomes the plain `.unconfined` shape.
- `a caller-named workspace plus provision is refused before any side effect`
  is unrepresentable at the API; its guard duty moves to the TOOL layer as
  the relative-path refusal test (DispatchToolTests).
- New edge inputs at the tool layer: `"Provisioned"`, `"provisioned "`,
  `""`, `"foo/bar"`, `"~/x"` → refused; `"/abs/provisioned"` → a grant;
  `"provisioned"` to an endpoint backend → `workspaceMeansNothingToAModel`.
  One test pins the refusal wording — it is the contract's replacement text.
- Both provisioning journeys (CoworkChoosesTheProvisionedLocationJourney,
  APreSpawnRefusalLeavesNoDirectoryJourney) and any other caller of
  `"provision": true` JSON (rg lists DispatchToolTests,
  RefusedBeforeAnySideEffectJourney, CancelAndFinishSettleBeforeTheyAnswer,
  StoreOnDisk comment) move to `"workspace": "provisioned"`.
- The six `unimplemented()` stubs in DispatcherTests are adjacent and are NOT
  filled or deleted. Failure count: 9 before, 9+N at red, 9 after green.

## Docs and rows

- dispatch-workspace.yml rows re-worded where they name `provision: true`
  (rows: cowork-chooses-location, rollback, endpoint-refusal) — same meaning,
  union spelling. dispatch-start.yml's trigger already argument-neutral.
- Tool-surface paragraphs of specs/2026-08-10-worktree-provisioning.md
  ("The location is not a caller argument", "What it will not do") re-worded
  to the union. ADR 027 untouched (ADR work is user-invoked only).

## Open questions for this round

1. Should `Workspaces.resolve` hard-fail if handed `.provisioned` (it would
   today silently return nil, i.e. treat a leak as unconfined — a masked
   bug), or is "consumed before resolve" + a test enough?
2. Is one refusal message for every non-`/`, non-`"provisioned"` string
   right, or should `~` get its own hint ("write the absolute path")?
3. Anything in the deltas above that breaks a caller we know about? (v2's
   caller population is us; receipts/journeys grep shows no relative or
   tilde workspace strings.)
