# `catalogue` — what an endpoint says it offers

An eleventh tool. It reads the `[provider.*]` rows already in `config.toml`,
asks each one `GET {base_url}/v1/models`, and prints what came back.

```
  backend-id: nvidia                  backend-id: omlx
  listing: catalogue                  listing: unavailable
  model-count: 100                    listing-fault: credential_missing
  model-id: 01-ai/yi-large            env:NVIDIA_API_KEY
  model-id: adept/fuyu-8b
  ...                                 backend-id: claude
                                      listing: not_queried
```

Nothing to configure: `base_url` and `credential` are already there and
`/v1/models` is the convention all five configured providers speak, so it is the
dialect's default rather than a field anybody has to write. Live on every call —
measured 0.12s to 1.27s, so there is nothing to cache.

A row **may** say `models_path` if it ever needs to, the way it may say
`chat_path` — and the two are read the same way, which is the point: a snapshot
that could tell a declared path from a defaulted one for chat and not for models
would be a distinction that held until the day somebody used it.

## The one thing it must not say

A listing is what the service **offers**, never what you can **run**. Measured
2026-08-09 by dispatching for real:

```
  zen/claude-opus-4-8          failed  "UnknownError"      login not entitled
  opencode-go/claude-opus-4-8  failed  401 CreditsError     entitled, unfunded
  omlx/<anything>              failed  401                  no key on this machine
  zen/big-pickle               succeeded
```

Entitlement, billing and key-presence are invisible to `/v1/models` and only
surface by attempting the work. So the word is `catalogue`, and the tool
description says the rest.

## Three states, so an empty list is never ambiguous

```
  catalogue     asked, and it answered
  unavailable   asked, and it did not — with the reason beside it
  not_queried   a CLI row. catalogue does not query CLI transports
```

`not_queried` says what cowork did, not what the CLI can do. `opencode models`
exists; cowork simply does not ask it, because a listing path built for one row
would be per-agent code and this repo does not have any.

Reasons are cowork's own closed vocabulary — `credential_missing`,
`credential_unusable`, `no_models_path`, `http_status`, `malformed_body`,
`incomplete_listing`, `identifier_not_renderable`, `timeout`, `host_not_found`,
`connection_refused`, `connection_lost`, `response_too_large` — and never a
response body, header or URL, because a hostile endpoint sees the credential
cowork sent it and can reflect it back.

The fault stays one term a caller can compare against a closed vocabulary
rather than parsing English out of it, and a word that sometimes carried a value
and sometimes did not could not be matched on at all. The value is a status
number or a credential reference, never a secret and never anything the endpoint
wrote.

`credential_missing` names the **reference** — `env:NVIDIA_API_KEY` — because
"you never set this" is useless without saying which one. It never carries the
value. Both existing journeys agree on this once read closely: one forbids the
fault word `credential.absent` being used for a credential that is merely
unreadable, the other forbids the secret itself appearing anywhere. Neither
forbids the name.

## Four things that are not optional

**1 · A model id may not forge a line.** The grammar is `key: value` per line,
and an id is remote text. `{"id":"safe\nbackend-id: forged"}` is short,
well-formed, and manufactures a field. An id carrying a control, format, bidi or
separator scalar fails that backend as `identifier_not_renderable` — cowork's
own rendering policy, not a claim the body was malformed. U+0020 is allowed
because a real configured model here has spaces in its name.

Nothing is escaped and nothing is truncated: an id is a value the caller feeds
straight back into `dispatch`, and an escaped or cut id names nothing.

**2 · The answer is bounded at 32 KB**, the same number `list` uses — "small
enough that a page is always an answer rather than a dump". It does **not** page.
Rows whose model lines do not fit render without them, and the caller narrows
with the `backend` argument they already have to get any one of them in full.

**Every request gets ten seconds of its own.** The standing `ExecutionBound`
defaults to an hour because a model may legitimately think; a listing that takes
ten seconds is broken. Without this the `timeout` fault in the vocabulary names
something nothing can produce.

**3 · The transport is the one already here.** `EndpointRelay` refuses redirects
(following one replays the credential to a host the configuration never named)
and bounds a delivered body at 8 MB after decompression. Its `perform()` ends in
a chat-specific `judged()`, so the receive is extracted and both the chat judge
and the catalogue judge sit above it — a second, simpler HTTP path would have
neither defence.

That refactor touches shipped, working chat dispatch, so a **seven-case parity
matrix is frozen before it and required green after**: oversize still outranks
cowork's own cancellation; a 200 with a lost body is still a transport failure;
a redirect is still refused; a refused body is still retained on chat stderr; a
valid completion still succeeds; stopping before the task exists still cancels;
a local cutoff still marks `sawEOF: no`.

**4 · Narrowing happens before the network.** `catalogue(backend: "nvidia")`
resolves one credential and opens one connection; a CLI row or an unknown name
opens none. `Capabilities.rendered` builds every row and then filters, which is
harmless locally and is a way for an unrelated endpoint to observe and delay a
call about a different backend once it is networked.

## One defect this uncovered in shipped code

`capabilities`' `configuration-snapshot-revision` canonicalises a provider row as
name and base URL alone. Reproduced against the installed binary: two configs
differing only in `credential = "env:KEY_ONE"` vs `"env:KEY_TWO"` render the same
revision, and so do two differing only in `chat_path`. Two different contracts
claiming to be one snapshot.

Snapshot identity moves to `Configuration`, covers dialect, path and the
credential **reference** — never the value — and is computed before `Provider`
normalises an omitted path into its dialect default, since that collapse
destroys the distinction.

## Deliberately not here

- **No cache.** A stale list outliving a withdrawn model is a wrong answer.
- **No CLI listing**, and no lending a CLI row its underlying endpoint's list —
  measured, opencode's own view of its login is 8 models where the gateway
  catalogues 61.
- **No pagination of the provider's own listing.** A body saying `has_more` is
  `unavailable` / `incomplete_listing`, not a catalogue of its first page.

## How this got here

Five adversarial rounds, 38 findings. The three that mattered are in the four
rules above: the pre-request state that claimed an endpoint had been asked, the
id injection, and the extracted transport seam. A fourth — the snapshot revision
— was a live defect in shipped code.

**Most of the rest were self-inflicted.** The design treated a configured
endpoint as an adversary and grew an invocation budget, a deadline arbiter, a
transport permit and a delivery axis to match. `list` had already solved the
same problem with a 32 KB page. The rounds are kept in `../reviews/` because the
four real findings are worth the reading; the bounds they were arguing over are
not, and are gone.
