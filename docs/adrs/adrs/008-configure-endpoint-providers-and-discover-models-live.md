# ADR 008: Configure endpoint providers and discover models live

## Status

Accepted — 2026-08-01

## Purpose

Represent an HTTP provider as a trusted configured endpoint and derive dispatchable model backends from live discovery rather than static model declarations.

## Context

A provider and a model are not the same thing. One local server may expose many models and that set may change without cowork's configuration changing. Endpoint locations, URL layouts, and credentials also vary independently: a local endpoint may require authentication, and a hosted endpoint may use a non-standard resource prefix while still speaking a reviewed protocol.

Hard-coded providers or model lists would drift and make availability a stale promise.

## Decision

1. **A provider is declared in trusted global configuration, or by a project under the narrow grant of ADR 004.** A provider names a reviewed dialect, base URL, protocol resource paths where required, optional credential reference, and discovery settings. No provider is named in Swift.

   A **global** provider may do all of that. A **project-declared** provider ([ADR 004](004-bound-configuration-authority-by-origin.md) clauses 8 and 9) is the narrow case: it is namespaced to its origin, visibly attributed, refused by name if its identifier collides with a global provider, and may not carry a credential reference at all. Every other rule in this record applies to both.

2. **A provider is an endpoint; a dispatchable backend is a provider/model pair.** Backend identifiers are stable strings of the form `provider/model`, with escaping rules defined in the configuration reference. Models are not duplicated as individual configuration tables.

3. **Model availability is discovered live.** The provider's reviewed dialect performs model discovery. `capabilities` reports the models observed at that time with `observed_at`; a newly loaded model becomes dispatchable without a config edit.

4. **A provider that cannot perform the configured discovery protocol is unavailable in v1.** Cowork does not invent a static model list or assume a default model. The diagnostic identifies the failed discovery operation.

5. **Location and authentication are independent.** Loopback, LAN, and hosted URLs use the same endpoint path. HTTP is permitted only when explicitly configured and is reported as an insecure transport; cowork never silently upgrades, downgrades, or rewrites the URL. HTTPS uses the operating system trust store and hostname verification, and v1 provides no switch to disable certificate validation.

6. **URLs contain no secrets.** User-info components and credential query parameters are refused. Authentication comes from a supported reference and is materialised only as [ADR 006](006-materialise-credentials-and-worker-environments-explicitly.md) permits.

7. **Credential identity is fixed for one dispatch.** The configured reference is bound to this provider and its resolved value does not change mid-conversation. A `follow_up` is a new dispatch and resolves it afresh under [ADR 006](006-materialise-credentials-and-worker-environments-explicitly.md).

8. **Unknown dialects and keys fail closed.** Cowork never falls back to an OpenAI-compatible shape merely because no recognised dialect was supplied. Request path, auth shape, discovery shape, and response parser are selected together by the dialect; [ADR 005](005-load-configuration-as-a-strict-immutable-snapshot.md) owns strict loading.

9. **Capabilities are advisory, dispatch is authoritative.** Availability can change between discovery and use. Dispatch validates that the requested model was in a current discovery result and still reports any provider-side “model unavailable” response truthfully rather than substituting another model.

10. **Provider errors remain provider errors.** Reviewed structured error codes and messages are preserved after secret redaction. A generic HTTP diagnostic is used only when the response does not match the dialect's declared error shape.

11. **Profiles filter provider visibility but do not change provider identity.** A profile may include a whole provider, meaning all of its currently discovered models, or an exact provider/model selector. [ADR 012](012-select-visible-backends-with-project-profiles.md) owns that resolution.

## Consequences

- Adding an endpoint is a global config edit, and adding a model to an existing server needs no cowork change.
- `capabilities` can be slower or unavailable because it observes the network rather than returning stale declarations.
- Providers without a model-discovery operation are outside the v1 endpoint contract.
- A model name typo fails at dispatch or capability resolution rather than at config load.
- Credential and endpoint origin remain bound, preventing a project from redirecting a globally named secret.

## Confirmation

The decision holds when no provider or model is hard-coded in runtime sources, the same path serves local and hosted endpoints, a live model addition appears without configuration change, and a missing or rejected credential never appears in records or diagnostics.

## Provenance

Re-cut from the provider and model decisions in original ADR 005 and the provider-neutral endpoint evidence in original ADR 001. Project-declared endpoint providers are permitted under the narrow grant in ADR 004.
