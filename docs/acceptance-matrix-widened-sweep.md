# The sweep, made large enough to mean something

**Measured 2026-08-13, on `widen-sweep` branched from `workspace-rules` at
`398e954`.** Every number below was produced by a run performed in this
session. Nothing is carried over.

---

## 1 · Why this was needed, and one correction to the brief

The previous audit planted **thirty** mutations and found eleven survivors. The
eleven were closed. But thirty samples over a 268-row matrix is not a
measurement of the matrix — it is a measurement of thirty rows.

Counted before this sweep began:

```
  rows in the matrix                          268
  rows that had EVER had a mutation planted    63   (24%)
  rows never measured at all                  205   (76%)
```

`dispatch.redaction` — twelve rows, all of them about a credential not reaching
a boundary a caller can read — had **never had a single mutation planted**.

### The correction

The brief for this work stated *"100% mutation survival in capabilities ·
catalogue · hands — every rule those three tools claim to enforce can currently
be broken with nothing going red."*

**That is a stale reading, and the repair it describes had already landed.**
`docs/evidence/survivor-repairs-2026-08-12.json` records all five of those
areas' survivors re-measured and **CAUGHT**. The 100% figure comes from the
`acceptance-matrix-trust-audit.md` snapshot taken *before* those repairs.

The brief's underlying instinct was still right, for a different reason: those
areas had only ever received **five or six mutations in total** — one for
`capabilities` across ten rows, one for `hands` across fourteen. "Repaired"
meant five specific rules bite, not that the areas were covered. So they were
swept properly here, and they produced seven of the fifteen survivors below.

---

## 2 · What was measured

```
  area                  planted   caught   survived   survival
  ------------------------------------------------------------
  capabilities              14       10          4      28.6%
  catalogue                 20       14          6      30.0%
  hands                     16       13          3      18.8%
  dispatch.redaction        17       16          1       5.9%
  credential                18       17          1       5.6%
  session + monitor         17       17          0       0.0%
  ------------------------------------------------------------
  TOTAL                    102       87         15      14.7%
```

- **102 mutations**, against thirty in the previous sweep.
- **75 distinct rows** measured, of which **64 had never been measured before**.
- **0 aborted, 0 inconclusive, 0 build breaks** in the counted set.
- Coverage of the matrix rose from **24% to 47%** of rows ever measured.
- Survival fell from **36.7% to 14.7%**.

### How each verdict was protected

Every mutation ran through `scripts/mutate.py`, which is serial by construction
— one mutation in the tree at a time — and credits a red **only when the run
names a failing test**. A red that names nothing is `INCONCLUSIVE` and is never
counted as a catch, because under load this suite has descheduled a test for
six to fourteen seconds and a starved test manufactures a *false CAUGHT* — the
dangerous direction.

Audited across all 102 counted records:

```
  baseline green before plant        102 / 102
  post-revert control green          102 / 102
  tree clean after revert            102 / 102
  canary /tmp/cowork-must-not-exist   absent before and after, every mutation
  CAUGHT verdicts naming a real test  87 /  87
```

**Suite-level confirmation.** The tree was returned to its baseline and the full
suite re-run through Xcode: **2152 tests, 2151 passed, 1 failed** — the
deliberate placeholder `keeps a dispatch alive after its caller exits`, and
nothing else. Byte-identical to the baseline taken before any mutation. Nothing
was left planted.

---

## 3 · The fifteen survivors

Each line is a rule genuinely broken at the product site while its row's own
verifier reported success.

| # | Row | Rule broken, at the site the rule lives |
|---|---|---|
| `cap09` | `capabilities.a_caller_can_see_every_configured_backend_before_dispatching` | **Every rejected backend deleted from the answer** |
| `cap03` | `capabilities.a_row_never_contradicts_the_configuration_that_is_loaded` | A rejected row gets a fresh filesystem word instead of `not_performed(configuration_rejected)` |
| `cap05` | `capabilities.an_endpoint_row_carries_a_live_reachability_observation` | A status no longer outranks a fault that followed it |
| `cap11` | `capabilities.a_probe_is_an_observation_and_never_re_decides_configuration` | Snapshot revision folds in a per-call clock, so it changes between two asks |
| `cat13` | `catalogue.a_listing_that_did_not_happen_says_which_stop_it_reached` | **Oversize-vs-fault order inverted** — cowork's own ingress limit reported as the provider's fault |
| `cat02` | `catalogue.an_endpoints_own_listing_comes_back_whole` | A member with no readable `id` is skipped instead of failing the listing |
| `cat05` | `catalogue.an_endpoints_own_listing_comes_back_whole` | `has_more` ignored — a first page called a catalogue |
| `cat06` | `catalogue.an_endpoints_own_listing_comes_back_whole` | Duplicate-key scan disabled |
| `cat12` | `catalogue.a_listing_that_did_not_happen_says_which_stop_it_reached` | `connection_refused` collapsed into `transport_fault` |
| `cat20` | `catalogue.the_snapshot_revision_identifies_the_row_it_answered_about` | Dialect dropped from the revision digest |
| `hnd04` | `hands.a_writer_is_proven_and_silence_is_not_proven` | A directory at the proof path passes the existence guard |
| `hnd12` | `hands.a_model_bearing_cli_row_probed_as_row_model_is_proven` | Snapshot revision replaced by a constant |
| `hnd13` | `hands.a_writer_is_proven_and_silence_is_not_proven` | Probe workspace changed from `.granted` to `.provisioned` |
| `red06` | `dispatch.redaction.a_resolved_credential_is_at_no_boundary_a_caller_can_read` | Longest-first pattern ordering reversed |
| `cred11` | `credential.source.a_configuration_source_is_an_absolute_path` | `(st_dev, st_ino)` object identity weakened |

### The three that matter most

**`cap09` is the defect that motivated the entire audit programme, and its row
still does not notice it.** Deleting every configuration-rejected backend from
`capabilities` is the original reported bug. The row's first stated outcome is
*"One row comes back for every backend in the snapshot, accepted and rejected
alike."* The rule was deleted and `CapabilitiesLooksAndDoesNotRunJourney` stayed
green. This is the single most important finding here: the row most specifically
written against a known defect does not catch that defect.

**`cat13` restores a historical defect the source itself documents.** The
comment at the site reads *"OVERSIZE FIRST, and the order is the decision …
Reading the fault first would report cowork's own limit as something the
provider did — and this had it backwards."* The fix landed; **no row guards
it**. Swapping two lines puts the bug back with nothing going red.

**`cap03` breaks the rule ADR 005 exists for.** A rejected row is described by a
fresh filesystem look — the "second opinion that could contradict the
configuration the running server is actually serving from" the type's own header
forbids.

### One survivor argued, not asserted

**`red06` is a real row weakness, not an equivalent mutant.** Reversing
longest-first ordering is behaviourally identical *only when at most one
credential is resolved*, and
`AResolvedCredentialIsAtNoBoundaryACallerCanReadJourney` resolves exactly one
(`RedactedCredential.cli`, at two sites, verified by reading the fixture). With
two resolved values where one is a prefix of the other, the shorter pattern
matches first and leaves the remainder of the longer value in the published
stream — which is precisely what the ordering exists to prevent, and precisely
what the row promises does not happen. **The fix is a second credential in the
fixture, not a change to the rule.**

### One survivor whose attribution I must qualify

**`hnd12`'s promise is not among its row's own bullets.** I attributed the
snapshot-revision claim to
`hands.a_model_bearing_cli_row_probed_as_row_model_is_proven`, whose four
bullets are about refusal, `proven`, `backend-id` and `transport` — none
mention the revision. The honest reading of its survival is therefore not "this
row is weak" but **"no `hands` row asserts that the revision matches the one
`capabilities` derives from the same configuration"**, though `Hands.swift`'s
header states that a second derivation would be a second opinion and that two
answers disagreeing about it would be a lie. That is a coverage gap in the
`hands` rows, not a defect in this one.

---

## 4 · Areas NOT reached, named

A sweep that quietly stopped at the easy ones is exactly the number this work
exists to distrust. **141 of 268 rows have still never had a mutation planted**,
and every one of them is in `dispatch.*` except two `hands` rows:

```
  dispatch.enumeration   20      dispatch.durability      6
  dispatch.output        12      dispatch.purge           6
  dispatch.lifecycle     10      dispatch.workspace       4
  dispatch.endpoint      10      dispatch.containment     4
  dispatch.standing      10      dispatch.observe         3
  dispatch.continuation  10      dispatch.invocation      3
  dispatch.start          9      dispatch.profiles        3
  dispatch.next_call      9      dispatch.providers       3
  dispatch.model          8      dispatch.launch          3
                                 dispatch.stream_json     3
  hands                   2      dispatch.verdict         2
                                 dispatch.configuration   1
```

**There is also a known, unclosed backlog this sweep did not touch:**
`docs/evidence/mutation-sweep-widened-2026-08-12.json` records **24 survivors
that appear in no repair file** — `dispatch.purge` (5), `dispatch.output` (4),
`dispatch.enumeration` (4), `dispatch.start` (2), `dispatch.source` (2),
`dispatch.model` (2), and one each in `endpoint`, `lifecycle`, `continuation`,
`configuration` and `containment`. Those are measured and open, separately from
the fifteen found here.

---

## 5 · Findings that are not survivors

**Two journey suites back no row at all.**
`ACataloguePagesRatherThanCuttingJourney` and
`ACatalogueRequestIsAGetAndNothingElseJourney` appear nowhere in column 1 of
`use-cases/verifiers/journeys.tsv`. Both pass; neither is any row's acceptance
evidence, so `uc verify` never consults them. The paging rule and the
GET-shape rule are tested and unbound.

**One row passes by luck.**
`credential.source.which_source_answered_enters_no_identity` compares two whole
`capabilities` renderings for byte-identity, but a rendering carries
`reachability-observed-at` at **one-second wall-clock precision**. Two runs
matched only because both landed inside the same second. That arm is a
coincidence, not a rule, and will flake.

**Three bullets are unfalsifiable at any product site.**
`credential.source.the_file_supplies_values_and_nothing_else` promises that the
credential file cannot overwrite a declared name, that a file-only name reaches
nothing, and that `PATH` in the file does not become the child's `PATH`. The
parsed credential map is never handed to `ChildEnvironment` at all, so there is
no single edit that could break them. True by construction is not the same as
tested.

**One clause is masked by a second mechanism.** The `O_CLOEXEC` claim on the
pinned configuration directory is unobservable: `ProcessControl` spawns with
`POSIX_SPAWN_CLOEXEC_DEFAULT`, which closes every descriptor but the three
dup2'd handles regardless. Removing `O_CLOEXEC` would survive — not because the
row is badly written, but because the belt is hidden behind the braces. No
mutation was planted for it; a predictable survivor buys nothing.

**One clause has no observable consequence with today's fixtures.**
`session.a_live_session_keeps_the_driver_it_started_with` requires the driver
fingerprint be *stored rather than recomputed on read*. Both processes hold
`cowork-session-v1` at version `1`, so a recomputed value is byte-identical to
the stored one and the journey stays green against exactly the build the
comment says the stored field exists to prevent. Observing it needs a second
reviewed driver version.

---

## 6 · Instrument findings

**A sibling agent editing `Sources/` silently invalidated four measurements.**
A subagent authoring mutations edited production source to check that its
mutations compiled, despite a brief forbidding it. The harness's cleanliness
gate caught it — `hnd13`–`hnd16` aborted with *"tree dirty before"* rather than
producing verdicts — and forensics on `clean_after_revert` located the first
contaminated mutation exactly (`hnd12`). All five were re-run on an isolated
detached worktree and are reported from that run alone.

**The gate is conservative in the safe direction.** `tree_clean()` reads
`git status --porcelain`, which reports stat-dirty files whose bytes are
unchanged. That can abort a mutation that would have been fine; it cannot
produce a false verdict. `git diff --quiet` would be content-accurate, but
aborting too often is the right failure for a safety gate, so this is recorded
rather than changed.

**A host hook false-positives on a filename.** `block-xcode-cli.py` matches the
substring `swift` anywhere in a Bash command, so reading
`Sources/Cowork/main.swift` with `sed` is refused as a raw Swift CLI
invocation. Harmless here — the Read tool is the better instrument anyway — but
it will refuse commands that merely name a `.swift` file.

---

## 7 · What a reader may take from this

**Trust:**

- The 14.7% survival figure, over 102 mutations and 75 distinct rows, each with
  a green control on both sides and a named failing test behind every catch.
- `session`, `monitor`, `credential` and `dispatch.redaction` are genuinely
  well guarded — 50 mutations between them, 2 survivors. The redaction area in
  particular caught a total bypass of the inbound redactor through **six**
  independent rows.

**Do not yet trust:**

- `capabilities` and `catalogue`. Ten of the fifteen survivors are theirs, and
  a green row in either area is materially weaker evidence than a green row in
  `session` or `credential`.
- Any claim about the 141 rows nothing has ever measured. They are not known to
  be good; they are unmeasured, which is a different sentence.

**Not done here.** The fifteen survivors are diagnosed and recorded; **none of
them has been repaired.** Each needs its test moved to the layer where the rule
lives — the fix is the row, never the rate — and that is the next piece of work,
alongside the 24 older survivors listed in §4.
