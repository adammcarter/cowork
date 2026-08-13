# Making the fifteen survivors bite

The widened sweep of 2026-08-13 planted 102 mutations across six areas and
recorded **87 caught, 15 survived — 14.7%**. It diagnosed; it repaired nothing.
This is the repair, measured with the same harness over the same 102 mutations.

```
  before   102 planted   87 caught   15 survived   14.7%
  after    102 planted  100 caught    2 survived    2.0%
```

Evidence: `docs/evidence/mutation-sweep-survivor-repairs-2026-08-13.json`.
Tree clean after every revert, canary absent before and after every mutation,
no INCONCLUSIVE and no BUILD_BROKE.

## What a "survivor" means here, and it is narrower than it sounds

The harness scores each mutation against **the row's own verifier**, read from
`use-cases/verifiers/journeys.tsv` — not against the whole suite. So a survivor
is *"this row's own journey does not catch its own rule"*, which is the right
standard: a row whose verifier cannot fail on the promise the row makes is a row
nobody should trust. It is not the same claim as *"nothing in the repo catches
it"*, and two of the fifteen turned out to be caught elsewhere all along.

## The thirteen that now bite

Each was closed by re-planting the exact mutation at the product site, watching
the named red, reverting, and confirming the tree clean.

| id | the rule | why it did not bite | the fix |
|---|---|---|---|
| **cap09** | one row per backend, accepted **and rejected** | its fixture configured **no rejected backend at all**, so deleting every rejected row changed nothing it could see | a rejected row in the fixture, and presence asserted as a set **and** a count |
| cap03 | a rejected row gets no filesystem verdict | same empty fixture; the matrix loop never reached the `cli/rejected` arm | the rejected row, plus its own named promise |
| cap05 | a status outranks a fault that arrived after it | every arm delivered a status with nothing following it | an endpoint that answers 200 then drops the connection mid-body |
| cap11 | the revision never moves per call | the two calls landed in the **same wall-clock second**, so a 1s-resolution clock in the digest read identically twice | the calls now straddle a clock tick |
| cat02 | an unreadable member fails the whole listing | the wholeness row's fixtures all parse cleanly | a body with a member carrying no `id` |
| cat05 | `has_more` is never rendered as the whole listing | same | a body that says there is more |
| cat06 | a repeated `has_more` cannot fake completeness | same | `true` then `false`, which Foundation resolves to `false` |
| cat12 | `connection_refused` ≠ `host_not_found` | nothing asserted the transport words were distinct | a closed port beside an `.invalid` host, asserted as a pair |
| cat13 | the ingress bound is **cowork's** limit | nothing served a body past 8 MiB | a stub that floods ~10 MiB of otherwise-valid listing |
| cat20 | the dialect is part of snapshot identity | changing `kind` also changes the paths it defaults to, so the revisions differed on the **side effects** | both rows spell out the same chat and models paths |
| hnd12 | `hands` and `capabilities` derive one revision | the row asked only that the line be **present**, which any constant satisfies | compared against `capabilities`, across two configurations |
| hnd13 | the probe runs in the granted probe directory | every fixture writes to the **absolute** path and would hit it from anywhere | a worker that writes only when its cwd holds the proof path |
| cred11 | a `.env` that IS the configuration is refused on identity | the shared inode was refused for its **permissions** first — 0644 — and both gates say `untrusted` | the planting holds it at 0600, and the test reads which refusal came back |

The shape repeats: **the test was aimed one layer beside its rule, or its
fixture never reached the rule at all.** Four of the thirteen (cap03, cap09,
cat02, cat05, cat06) were fixtures that could not express the case; three
(cap11, cat20, cred11) passed on a coincidence or a side effect.

## The two that remain, and why

**`hnd04` — an equivalent mutant, measured rather than argued.** Dropping the
is-directory half of the existence guard changes no observable behaviour,
because a directory at the proof path is refused three independent ways: that
guard, the regular-file type guard added for the symlink defect, and the read
itself, which cannot open a directory. Defeating the first two *together* still
left the suite green, and reading a directory as a file fails at the OS. The
behaviour is now tested regardless — nothing tested it before.

**`red06` — unreachable from the row, so it moved one layer down.** The
longest-first sort protects a value that is a prefix of another. But the shipped
product resolves **at most one credential per dispatch**: `Descriptor.resolvedCredential`
and `Provider.resolvedCredential` are both `String?`, and both construction sites
in `Dispatcher` wrap that single optional in a one-element array. A one-element
array is already sorted, so no configuration a person can write reaches the
comparison and no journey can either — the brief's suggested fix, a second
prefix-overlapping credential in the fixture, is not expressible through the
configuration surface.

It is not worthless code: it is the guard standing in front of the first build
that redacts two values together, and losing it would leak the **tail** of the
longer value while looking perfectly redacted. So it is pinned at the layer it
lives, in `Tests/CoworkKitTests/ALongerCredentialWinsTheMatchItShouldHaveHadTests.swift`,
where the exact mutation is **CAUGHT**. The row-scoped sweep still records
SURVIVED because it runs the journey, and that number is honest: the row's own
verifier cannot reach this rule, and no fixture will make it.

## Suite

Xcode counts **cases**; `swift test` counts **functions**. These are Xcode
numbers throughout and are not comparable with `swift test` totals.

```
  baseline   2152 cases   2148 passed   4 failed
  after      2167 cases   2166 passed   1 failed
```

The +15 cases are exactly the new tests. The one remaining failure is the
deliberate `keeps a dispatch alive after its caller exits`, which must always be
present. The three load-sensitive flakes named in the flake notes did not fire
on the closing run; they fired on the baseline, which is what they do.

Fifteen use-case rows re-verified with `uc verify --row` after the change, all
VERIFIED_LOCAL, with nothing stale, suspect or invalid. The 253 UNPROVEN and 12
unbound rows matrix-wide are the pre-existing state this work did not touch.
