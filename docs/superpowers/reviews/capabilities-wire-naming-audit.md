# Capabilities Wire Naming Audit

## Verdict

**Do not land this vocabulary unchanged.**

There are three correctness blockers in the wire, not merely cosmetic naming issues:

1. `backend-display` is presentation text, but `capabilities` does not return an exact operational backend identifier that a caller can pass to `dispatch(backend:)`.
2. `interactive` and `session` assert `configured_unverified` without evidence that either capability was declared.
3. `reachability` cannot represent a rejected endpoint honestly because its built vocabulary lacks the already-agreed “not performed due to configuration rejection” state.

After those are corrected, the remaining work is mostly precision and consistency.

## Rename Table

Ranked by how badly the current vocabulary can mislead.

| Rank | Current name/value | Verdict | Replacement | Reason |
|---:|---|---|---|---|
| 1 | **Missing exact backend selector** | **ADD** | `backend-id: <exact identifier>` | `backend-display` is escaped presentation text and cannot safely be copied into `dispatch(backend:)`. This tool exists to choose a backend before any `status` record exists, so an exact operational identifier is mandatory. The identifier needs a canonical safe wire grammar; otherwise use a reversible machine encoding. |
| 2 | `interactive: configured_unverified` | **REMOVE NOW** | Later: `interactive: not_declared \| declared_unverified` | The value currently claims a declaration that the row did not establish. Do not hardcode `not_declared` either: that would be false for a declaration the current descriptor model discarded. Emit the field only after the snapshot records the distinction. |
| 3 | `session: configured_unverified` | **REMOVE / RENAME LATER** | Later: `follow-up: not_declared \| declared_unverified` | `session` is vague, duplicates `interactive` in the current implementation, and is not backed by a descriptor field. `follow-up` aligns with the actual public operation and should appear only when the declaration is preserved. |
| 4 | `reachability: not_checked` on a configuration-rejected endpoint, or no representable alternative | **CHANGE VOCABULARY** | `not_performed(configuration_rejected)` | `not_checked` means an eligible endpoint was deliberately not contacted. A rejected endpoint was not eligible for the check. The built two-value vocabulary cannot state that distinction. |
| 5 | `executable-display` | **CHANGE** | `launch-path-display` | The value is the absolute pathname frozen in the snapshot and passed to `posix_spawn`; it is not evidence about executable file identity or bytes. |
| 6 | `executable-truncated` | **CHANGE** | `launch-path-truncated` | Two executable-looking display fields exist. The current name does not say which one the flag qualifies. |
| 7 | `configuration` | **CHANGE** | `configuration-admission` | `configuration: accepted` can read as an overall positive backend verdict or whole-configuration result. The fact is narrower: this descriptor was admitted to this snapshot. |
| 8 | `candidate_by_metadata` | **CHANGE** | `candidate` | The basis line already states how the conclusion was reached. The current value is implementation-speak and duplicates `launch-preflight-basis`. Scoped as `launch-preflight: candidate`, it remains visibly short of availability. |
| 9 | `configuration-reason-display` | **CHANGE** | `configuration-rejection-display` | The field exists only when admission is rejected. “Rejection” ties it directly to that state and is clearer than the generic “reason.” Keep `-display`; `rejected-because` would lose the structural warning that this is rendered text. |
| 10 | `snapshot-revision` | **CHANGE** | `configuration-snapshot-revision` | The current name does not identify what was snapshotted. The longer name removes ambiguity with dispatch, record, or response revisions. |
| 11 | `filesystem_look` | **CHANGE** | `filesystem_check` | “Look” is conversational but imprecise on a protocol wire. “Check” still says no launch occurred and covers path resolution, file type, and execute metadata. |
| 12 | `not_performed_due_to_configuration_rejection` | **CHANGE** | `not_performed(configuration_rejected)` | Same meaning, materially shorter, and structurally consistent with `unavailable(absent)`. Use it for CLI preflight and endpoint reachability where applicable. |
| 13 | `configured_unverified` | **CHANGE WHEN CAPABILITY FIELDS RETURN** | `declared_unverified` | The evidence comes from a descriptor declaration, not from general configuration acceptance. This also pairs naturally with `not_declared`. |
| 14 | `configured-executable-display` | **KEEP** | — | Fine. |
| 15 | `backend-display` | **KEEP, BUT INSUFFICIENT ALONE** | — | Fine as presentation text and coherent with `list`. It must sit beside `backend-id`, not replace it. |
| 16 | `endpoint-display` | **KEEP** | — | Fine. |
| 17 | `launch-preflight` | **KEEP** | — | Fine. |
| 18 | `launch-preflight-basis` | **KEEP** | — | Fine. |
| 19 | `transport` | **KEEP** | — | Fine. |
| 20 | `reachability` | **KEEP** | — | Fine once its state vocabulary is complete. |
| 21 | `accepted` / `rejected` | **KEEP** | — | Fine under `configuration-admission`. |
| 22 | `unavailable(absent)` | **KEEP** | — | Fine. |
| 23 | `unavailable(not_a_file)` | **KEEP** | — | Fine. |
| 24 | `unavailable(not_executable)` | **KEEP** | — | Fine. |
| 25 | `unavailable(could_not_be_examined)` | **KEEP** | — | Fine. |
| 26 | `not_applicable` | **KEEP** | — | Fine. |
| 27 | `not_checked` | **KEEP** | — | Fine for an accepted endpoint that was deliberately not contacted. |
| 28 | `unknownBackend` | **KEEP CONDITIONALLY** | — | Keep if public error identifiers are globally lowerCamelCase, as with `cursorInvalid`. Do not rename this one error in isolation. |

## The `-display` Suffix

It is carrying real semantic weight on every current field that uses it:

- `backend-display`: transformed and unsafe to pass to `dispatch`.
- `configured-executable-display`: may be a bare configured spelling rather than the launch pathname.
- `launch-path-display`: transformed pathname evidence, not a reusable path string.
- `endpoint-display`: redacted and transformed, not the configured operational URL.
- `configuration-rejection-display`: rendered free text, not a stable machine reason.

Do not remove `-display` from any of them.

Every `*-display` field also needs one of two guarantees:

1. its input bound proves the complete value always fits; or
2. it has an adjacent, unambiguous `*-truncated` fact.

The current `executable-truncated` field fails the naming half of that rule because two executable displays are present. The implementation should also verify whether configured-executable, endpoint, and rejection displays can ever truncate without saying so.

## Capability Fields

The current two rows:

```text
interactive: configured_unverified
session: configured_unverified
```

are not merely badly named. They are unsupported claims.

The honest future grammar is:

```text
interactive: not_declared | declared_unverified
follow-up:   not_declared | declared_unverified
```

Those fields may return only after the immutable configuration snapshot preserves the declaration/absence separately for each capability. Until then, omit them. A constant `not_declared` would be no better than the current constant because the reader currently discards at least the session declaration.

`session` should not return. It does not name the public decision a caller is making. `follow-up` does.

## Complete State Vocabulary

Recommended closed spelling:

```text
configuration-admission:
  accepted
  rejected

launch-preflight:
  candidate
  unavailable(absent)
  unavailable(not_a_file)
  unavailable(not_executable)
  unavailable(could_not_be_examined)
  not_applicable
  not_performed(configuration_rejected)

launch-preflight-basis:
  filesystem_check

reachability:
  not_checked
  not_applicable
  not_performed(configuration_rejected)

interactive:
  not_declared
  declared_unverified

follow-up:
  not_declared
  declared_unverified
```

The last two fields remain absent until the descriptor model can produce those values honestly.

## Case and Separator Convention

The current mixture is coherent if the namespaces are explicit:

- **Field keys:** kebab-case  
  `launch-preflight-basis`, `backend-display`
- **Closed enum values and reason codes:** snake_case  
  `not_checked`, `filesystem_check`, `configuration_rejected`
- **Parameterized values:** `state(reason)`  
  `unavailable(absent)`, `not_performed(configuration_rejected)`
- **Public error identifiers:** lowerCamelCase  
  `unknownBackend`, `cursorInvalid`

That is preferable to renaming `unknownBackend` alone and making capabilities inconsistent with the shipped `list` errors. Put the convention in the generated protocol reference.

## Recommended Wire Shape

### Rejected CLI

```text
configuration-snapshot-revision: cw-snapshot-1-1d936e0c98e617bc

backend-id: claude
backend-display: «claude»
transport: cli
configuration-admission: rejected
configuration-rejection-display: «executable = claude (no such file in the worker's reviewed search path)»
launch-preflight: not_performed(configuration_rejected)
reachability: not_applicable
```

### Accepted CLI

```text
backend-id: real
backend-display: «real»
transport: cli
configuration-admission: accepted
configured-executable-display: «/bin/sh»
launch-path-display: «/bin/sh»
launch-path-truncated: false
launch-preflight: candidate
launch-preflight-basis: filesystem_check
reachability: not_applicable
```

### Accepted Endpoint

```text
backend-id: omlx
backend-display: «omlx»
transport: endpoint
configuration-admission: accepted
endpoint-display: «https://127.0.0.1:8062»
launch-preflight: not_applicable
reachability: not_checked
```

Capability-declaration lines are intentionally absent until backed by snapshot data.

## Landing Gate

Do not land until these four assertions are true:

1. Every row exposes an exact operational backend selector distinct from `backend-display`.
2. No row emits `interactive` or `session` from a constant.
3. Rejected endpoint rows can state that reachability was not performed because configuration was rejected.
4. `executable-display` and its truncation fact are renamed around pathname evidence, not executable identity.
