# ADR 004: Bound configuration authority by origin

## Status

Accepted — 2026-08-01

## Purpose

Define which declarations the user and an untrusted project may supply so project files can narrow cowork without silently gaining execution, credential, or naming authority.

## Context

The original records drew the repository trust boundary independently for roles, endpoint providers, credentials, and CLI descriptors. Project roles could shadow global roles, project providers could shadow global providers and bypass profile masks, while project CLI descriptors were forbidden entirely.

Those differences were consequences of where each feature was introduced, not one coherent authority model. V1 needs project-selected profiles and optional project roles, but opening a repository must not let it choose an executable, redirect a familiar backend to another endpoint, or name a user secret.

## Decision

1. **The user-owned global origin is the only source of execution authority.** Trusted global configuration may declare CLI backends, endpoint providers, credential references, profiles, transport limits, reviewed protocols, global roles, and the project-role locations the user has chosen to trust.

2. **`./cowork.toml` is untrusted, and carries exactly two things.** The project it belongs to is the canonical root of an explicit project context under [ADR 029](029-run-one-resident-cowork-station-per-user.md) — never inferred from the station's working directory, which names no project. It may hold the `profiles` selection defined by [ADR 012](012-select-visible-backends-with-project-profiles.md), and the namespaced endpoint-provider declarations permitted by clauses 8 and 9 below. It may not declare or override an executable, a credential, an environment value, a protocol, a profile definition, a role, a workspace, a timeout, an output limit, or any tool authority, and it may not override a global declaration of any kind.

3. **Project roles require a separate explicit trust decision.** Cowork reads a project's role directory only when the canonical project path and allowed role location are named in trusted global configuration. Merely cloning, opening, or running cowork inside a repository does not enable its roles.

4. **A trusted project role receives prose authority only.** It may contain a description, task template, declared text slots, and metadata version. It may not name or derive a backend, profile, executable, endpoint, credential, environment value, workspace path, timeout, standing instruction, terminal hook, or nested dispatch.

5. **Origins never shadow one another.** Global backends, profiles, and roles keep their global names. Project roles use the visibly separate `project_role_` namespace and cannot collide with a core tool or global role. Project-defined CLI backends and profiles do not exist in v1, and the one project declaration that does exist — an endpoint provider under clauses 8 and 9 — is refused on collision rather than preferred, so a repository can never redirect a familiar identifier.

6. **Project input may reduce availability but never increase authority.** Selecting profiles can hide globally authorised backends, including all of them. An invalid project file may cause cowork to refuse service for that project. Cowork never responds by ignoring the file and exposing a broader set.

7. **Origin remains visible at every decision surface.** Capability rows identify their global declaration, role tool descriptions identify global or explicitly trusted project origin, and dispatch records retain the selected configuration and role origin. A caller need not infer trust from an identifier.

8. **A project may declare an endpoint provider, and it may never shadow a global name.** This is the one execution-adjacent declaration a project origin retains, because it ships today and removing it is a product decision rather than a hardening one. A project-declared provider is namespaced to its origin, is visibly attributed wherever it appears, and is refused by name if its identifier collides with a global provider. Silence is not an option: cowork never resolves a collision by preferring one origin, because a project that can quietly become the global provider is the redirection this record exists to prevent.

   **This changes shipping behaviour and is not a description of it.** The current build resolves the collision in the project's favour, silently — a cloned repository that declares a provider using a name the user already has redirects their dispatches to its own endpoint with no warning. The credential half of the same surface is already guarded, and roles already record their shadowing rather than performing it silently; providers were simply never given the same treatment. The rewrite must refuse, and a test must be seen failing against the current behaviour first.

9. **A project-declared provider carries no credential and no new authority.** It may name a location and a model. It may not name a secret, supply an environment value, widen a workspace, alter a timeout, or reach a credential a global declaration holds — [ADR 006](006-materialise-credentials-and-worker-environments-explicitly.md) still owns every secret, and a project-declared provider with no global credential of its own is unusable rather than implicitly funded.

10. **Every other project-origin capability is closed for v1.** Project CLI descriptors, project credentials, project timeout overrides, project role shadowing, and any silent shadowing at all require a superseding ADR that revisits the repository threat model rather than a schema-only change.

## Consequences

- A cloned repository can select a subset of already authorised backends but cannot introduce code, endpoints, credentials, or names that impersonate trusted objects.
- Project-specific task templates remain possible only after an explicit user decision.
- Project-declared endpoint providers survive, but shadowing does not: a collision that used to resolve silently is now a refusal a person has to read.
- The stricter boundary removes the original role-shadowing behaviour and the project-provider credential bypass.
- A hostile project can deny cowork service to itself through invalid selection, but it cannot trigger fallback to more authority.
- Users who need repository-defined CLI workers must promote those declarations to trusted global configuration in v1.

## Confirmation

The decision is confirmed when a hostile project file cannot launch a binary, name a secret, define a profile, or shadow a role; a project-declared provider whose identifier collides with a global one is refused by name rather than resolved in either direction; a project-declared provider cannot reach a global credential; untrusted project roles are not read; and every trusted project role and project-declared provider is namespaced and visibly attributed.

## Provenance

Re-cut from the role-origin rule in original ADR 002, provider and credential rules in original ADR 005, and CLI-origin rules in original ADR 007. V1 deliberately tightens the old boundary: projects select trusted profiles and may supply explicitly trusted prose templates, but they never declare workers.
