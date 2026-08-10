# Plan v2 — workspace union (revises v1 after adversarial round 1)

Frame unchanged (user-decided): `workspace` becomes null · `"provisioned"` ·
absolute path (`^/`); `provision` deleted, no shim. Round 1 returned 7
BUILD-BLOCKING + 3 ADVISORY findings; every one is taken or closed with source
evidence below. What changed from v1 is marked ●.

## Mechanics

1. `Workspace` gains `case provisioned`, consumed inside `Dispatcher.dispatch`
   before resolution.
   ● **Finding 3 taken — resolve fails closed.** `FileSystemWorkspaces.resolve`
   switches exhaustively: `.unconfined` → nil, `.granted` → open/fstat,
   `.provisioned` → throws a typed `Unusable` error (never silent nil). A
   direct regression test pins it.
   ● **Finding 2 taken — the invariant moves below the tool boundary.**
   `resolve(.granted(path:))` refuses any path not beginning `/` with a typed
   `Unusable.notAbsolute(path:)` BEFORE tilde expansion (which is deleted —
   nothing legitimate reaches it: dispatch is tool-guarded, follow_up rebuilds
   from records that store canonical absolute paths). Direct resolver tests:
   `"foo/bar"`, `"."`, `"~/x"`, `"~"`.

2. Tool boundary decode: `.null` → `.unconfined` · `.string("provisioned")` →
   `.provisioned` · `.string` with `/` prefix → `.granted` · any other string
   → ONE refusal message (● finding 9 taken): it names the three branches and
   states that relative and `~` paths are not expanded. Non-string, non-null
   JSON (bool, number, object, array) → the existing shape refusal, extended
   to the union wording. `workspace` stays REQUIRED.
   ● **Finding 4 taken — exact schema branches:**
   `oneOf: [{type: null}, {type: string, enum: ["provisioned"]},
   {type: string, pattern: "^/"}]`. Tool-level tests for `null`,
   `"provisioned"`, `"/tmp"`, `false`, `0`, `{}`, `[]`, omitted key.

3. ● **Finding 5 closed with source + test.** main.swift:738 already refuses
   any undeclared key by name ("`X` is not an argument it declares") — the
   `declared` set is exactly what `provision` leaves. The old shapes
   `{"workspace": null, "provision": true}` and
   `{"workspace": "/abs", "provision": true}` are therefore refused before
   any side effect. A tool-level negative test pins both: refusal, no spawn,
   no directory, no record.

4. ● **Finding 6 closed with source + test.** In `Dispatcher.dispatch` the
   backend-resolution switch (Dispatcher.swift:484) RETURNS through
   `relayed()` for every endpoint route before the provisioning branch
   (Dispatcher.swift:585) can run; `relayed()` refuses any non-`.unconfined`
   workspace (1227) before opening a socket. Endpoint + `"provisioned"`
   cannot provision. The regression test still asserts all four negatives:
   no provision call, no root mutation, no spawn, no record.

5. ● **Finding 7 characterized with source + pinned.** `follow_up`'s launch
   call (Dispatcher.swift:1156-1186) passes neither `id:` nor
   `rollbackProvisioned:` — the child gets a fresh dispatch id, inherits the
   parent's PATH as `.granted` (1143), creates no directory, and never enters
   the workspace-root record namespace the sweep reads. A characterization
   test pins today's behaviour before the edit: provisioned parent +
   follow_up → same record fields, no second directory, sweep untouched.

6. ● **Finding 1 audited + pinned.** The literal `"provisioned"` as a
   workspace value appears NOWHERE in the repo (rg over Sources, Tests,
   use-cases, examples, scripts: zero hits) — no stale caller can be
   captured by the takeover. A regression test documents the new meaning
   explicitly so the takeover is a stated contract, not an accident.

7. ● **Finding 8 taken (smallest guard).** `list`'s workspace filter keeps
   its three-shape contract (omitted/null/string-exact) — no union — but the
   reserved token `"provisioned"` is refused by name with domain-explaining
   wording ("list filters recorded absolute workspace paths; provisioned is
   a dispatch selection, not a stored path"), because that one string now
   silently changes domain between tools. Other non-absolute strings keep
   today's match-nothing behaviour: that trap predates this slice.

8. ● **Finding 10 taken.** Edge set grows: omitted `workspace`, every
   non-string JSON type, `"~"`, `" /tmp"` (leading space), `"\n/tmp"`,
   full-width `"／tmp"` → refused; `"/"` and an ordinary absolute path →
   accepted. Existing v1 edges retained ("Provisioned", "provisioned ", "",
   "foo/bar", "/abs/provisioned").

## Unchanged from v1 (survived round 1)

Five wiring tests move to `workspace: .provisioned`; the caller-named+
provision test is deleted as unrepresentable, its guard duty replaced by the
union refusal; journeys move to `"workspace": "provisioned"`; rows re-worded
at red; records never persist the enum; endpoint refusal wording
`workspaceMeansNothingToAModel` pinned; 9 `unimplemented()` stubs untouched;
docs: provisioning spec tool-surface paragraphs; ADR 027 untouched.
