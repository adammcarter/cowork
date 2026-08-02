# ADR 002: Define the local single-user threat model

## Status

Accepted — 2026-08-01

## Purpose

Define the deployment and adversary assumptions that bound every security and containment claim in cowork v1.

## Context

Cowork runs executable agents and sends tasks to model endpoints. It therefore handles code, prompts, workspace files, credentials, and processes with real authority. Several original records used words such as “trusted”, “contained”, and “secret” without one record defining whom cowork is defending from.

Without a shared threat model, a per-dispatch secret can be mistaken for isolation between hostile workers, a workspace can be mistaken for a sandbox, and local process cleanup can be mistaken for proof that a remote provider stopped computing.

## Decision

1. **Cowork v1 is a local, single-user macOS tool served by one resident station.** [ADR 029](029-run-one-resident-cowork-station-per-user.md) binds that station to loopback, validates `Origin` and requires a credential for every non-discovery request. Those controls prevent another local account and an accidental browser request from reaching it; they are not isolation from a hostile process already running as this user. It runs as a stdio MCP server under the logged-in user's account on macOS 14 or later. It exposes no network listener and provides no multi-user service boundary.

2. **The user-owned global configuration is trusted administrative input.** It may authorise executables, endpoint URLs, credential references, profiles, and global roles.

3. **A project repository is untrusted input.** Opening or cloning a repository must not let that repository choose a local executable, name a credential, alter process-loader state, or silently replace a globally trusted backend or role. [ADR 004](004-bound-configuration-authority-by-origin.md) owns the enforceable authority matrix.

4. **A selected CLI worker is authorised but not isolated from the user.** It runs as the same UID and may have the same filesystem and keychain reach as any other process the user launches, except where the worker's own sandbox or operating-system policy says otherwise. Cowork v1 does not claim to sandbox a hostile CLI worker.

5. **Workers sharing the same UID are not security principals isolated from one another.** Per-dispatch tokens, directories, or environment marks prevent accidents and support attribution; they do not stop a determined same-UID process from inspecting another process's files or environment where macOS permits it.

6. **An endpoint provider is outside the local trust boundary.** It receives the task, protocol messages, and any tool results cowork sends. Selecting it is authorisation to disclose that data. A workspace grant does not upload the whole workspace automatically, but endpoint tool calls can cause permitted file content to be returned to the provider.

7. **Credentials cowork resolves are confidential inputs, not evidence.** Cowork keeps them out of project input and its own durable outputs as [ADR 006](006-materialise-credentials-and-worker-environments-explicitly.md) specifies. It does not claim to discover every unrelated secret a same-UID worker can read, encode, transform, or emit.

8. **Local containment and remote cancellation are different claims.** Cowork can supervise and inspect local processes it starts. For an HTTP dispatch it can stop its local request loop and close or cancel the request, but it cannot prove that the remote provider stopped inference, billing, caching, or downstream processing.

9. **The protection goals for v1 are narrow and explicit:**

   - stop untrusted project input from silently gaining execution or credential authority;
   - minimise accidental ambient authority given to a worker;
   - contain local processes that cowork can identify;
   - preserve secrets from cowork's own durable outputs; and
   - report limits and failures rather than claim a sandbox that does not exist.

10. **The following are not v1 security goals:** hostile same-UID worker isolation, multi-tenant separation, full filesystem confidentiality, prevention of every daemonised descendant, and verification of remote-provider deletion or cancellation. Any same-user client the station admits can manage a dispatch whose opaque ID it knows; owner and lineage fields organise work but are not access-control tokens, and the station credential is coordination rather than a boundary against this user.

## Consequences

- Users must treat selecting a CLI or endpoint as granting meaningful authority.
- Project configuration is intentionally less powerful than global configuration.
- A workspace means different enforceable authority on CLI and endpoint transports, which capability output must expose.
- Some “secrets” protect against mistakes rather than adversarial peers, and documentation must say so.
- Stronger hostile-worker isolation would require a different product boundary, such as a VM or privileged operating-system facility.

## Confirmation

This ADR is being followed when no documentation describes cowork as a sandbox, no project file can select executable or credential authority, known credentials cowork resolves are handled under [ADR 006](006-materialise-credentials-and-worker-environments-explicitly.md), and endpoint cancellation is described as best effort rather than proven remote termination.

## Provenance

Re-cut from the macOS and same-UID assumptions in original ADRs 003, 004, 005, 007, and 008, with the remote-endpoint boundary made explicit.
