# Station 5 brief · red for `catalogue`

Write the use-case rows AND the failing tests. **No production code.**

Design: `../specs/2026-08-09-catalogue.md`. Read it whole; it is short.

```
  CoworkKitTests   a rule, a vocabulary, an ordering
  CoworkTests      a JOURNEY: the real binary over stdio via StdioClient,
                   against StubEndpoint. Anything about a real socket.
```

Read `StubEndpoint`'s header comment before using it — answering before the
request has arrived is a fixture answering a question it was not asked, and it
has already cost this repo six false failures. `SentRequest` already exposes
`requestLine`, case-insensitive `headers` and `body`; do not build a second one.

## The behaviours

**It answers**

1. A complete 200 with a well-formed body → `listing: catalogue`, `model-count`
   equal to the number of `model-id` lines rendered.
2. `{"data":[]}` → `catalogue`, `model-count: 0`. A real answer, not an error.
3. A provider listing the same id twice renders it twice — `model-count` counts
   entries, not distinct ids. Filtering would be cowork editing the answer.

**It says why, when it cannot**

4. A declared credential that resolves to nothing → `unavailable` /
   `credential_missing`, **and no socket is opened**. Prove the second half with
   a counting spy, not by reading output.
5. A credential source that faults → `credential_unusable`, kept apart from
   `credential_missing`. Two fixes, two words.
6. A dialect with no models path → `no_models_path`, zero outbound work.
7. A non-200 → `http_status` with the number and nothing else from the response.
8. A body that is not the expected shape, a member with no `id`, an `id` that is
   not a string or is empty → `malformed_body`. A malformed member fails the
   whole backend; it is never dropped from the list.
9. `has_more: true` → `incomplete_listing`, never a catalogue of the first page.
10. A host that does not resolve, a host that refuses, a connection lost
    mid-body, and a hang → four distinct faults, not one.

**An id cannot forge a line**

11. `{"data":[{"id":"safe\nbackend-id: forged\nlisting: catalogue"}]}` produces
    no field named `forged` and no second row.
12. An id carrying any scalar in Cc, Cf, Cs, Co, Cn, Zl or Zp fails the backend
    as `identifier_not_renderable` — NOT `malformed_body`, because the body can
    be valid JSON and it is cowork's rendering policy that refused.
    Parameterise: `\n`, `\r`, NUL, a C1 control, a bidi override, U+200D,
    U+E000, U+FDD0, U+2028. The id must not appear in the output in any form.
13. U+0020 is accepted — a real configured model here has spaces in its name.
    U+00A0 and U+3000 are refused: the allowance is one character, not `Zs`.
14. An id is never escaped and never truncated. The exact decoded bytes, or the
    backend fails.

**It is bounded at 32 KB, and does not page**

15. An answer over 32 KB renders the rows that fit in full; the rest keep
    `listing: catalogue` and their `model-count`, lose their model lines, and
    say `models: suppressed`. Nothing is cut mid-line. Narrowing with `backend`
    then returns that one row in full — there is no cursor and none is needed.
15b. A row's own request gives up after ten seconds even though the standing
    `ExecutionBound` is an hour. Without this the `timeout` fault names
    something nothing can produce.

**Nothing the endpoint wrote comes back out**

16. An endpoint that reflects the `Authorization` header it received into its
    error body: the credential appears nowhere in the result, the fault, or any
    diagnostic. Plant a recognisable token and assert its absence.
17. The endpoint renders as scheme, host and port — plant a userinfo, a path and
    a query in `base_url` and assert none appear.

**Narrowing**

18. `catalogue(backend: "nvidia")` resolves one credential and opens one
    connection. Counting spies.
19. `catalogue(backend: "claude")` opens none and renders `not_queried`.
20. `catalogue(backend: "typo")` is refused against the closed vocabulary with
    zero outbound work.

**The request is the request it said it sends**

21. `GET`, no body, `Authorization` only where the row declares a credential,
    exact path composition, no chat headers or payload — asserted on the real
    request bytes. The stub must FAIL on anything else, or a POST carrying a
    chat payload would pass this whole suite.

**The refactor changes nothing about chat**

22. The seven-case parity matrix in the spec, frozen before extraction and green
    after. The first case is the one a transport-only suite cannot see: an
    over-large receive that cowork cancels itself still reports **oversize**,
    never blamed on the provider as a transport fault. The existing endpoint
    journeys are the rest of the guard and must not be edited to accommodate the
    refactor.

**The snapshot revision identifies the row**

23. Configs differing only in a provider's credential reference, only in its
    dialect, only in its chat path, or only in its models path each produce a
    different revision. Three of those four produce the same revision today —
    reproduced against the installed binary — so this is a regression test.
24. A row that omits a path and a row spelling out that dialect's exact default
    are two different snapshots. This is the case that proves identity was
    computed before `Provider` normalised the path away.
25. The resolved credential VALUE never affects the revision.

**The tool itself**

26. `additionalProperties: false`, reads `backend` and nothing else, a stray
    argument refused rather than ignored.
27. `capabilities` still contacts no endpoint. Its existing journey
    `an_endpoint_row_is_a_name_and_never_a_contact` must stay green.

## Rules

- Suite name == file name. Test names short and verb-first.
- Never a test that inspects Swift source text.
- Canary `/tmp/cowork-must-not-exist` asserted absent before AND after any test
  that runs a process.
- Parameterise over 0/1/many and the extreme input rather than near-duplicate
  cases. A parameterised test taking a single tuple argument is never registered
  by Swift Testing — give it two or more.
- The baseline is 1632 tests, 12 failing, all deliberate placeholders. It must
  not move except by the tests you add.

## Deliverable

Failing tests, the `use-cases` rows bound to them, and one line per behaviour
saying which it is: passes, not built yet, harness missing, or actually broken.
