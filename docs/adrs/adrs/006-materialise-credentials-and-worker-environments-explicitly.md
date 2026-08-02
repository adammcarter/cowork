# ADR 006: Materialise credentials and worker environments explicitly

## Status

Accepted — 2026-08-01

## Purpose

Keep credential values and execution-sensitive environment state out of configuration, command arguments, project input, and cowork's durable evidence.

## Context

A backend may need an API key, an agent-specific token, or selected environment values. Passing the MCP server's whole environment to every CLI is convenient but grants accidental authority and lets host or project state influence execution invisibly. Placing secrets directly in TOML, argv, URLs, diagnostics, or role text makes them durable or observable through process inspection.

Cowork cannot promise to find every unrelated secret a worker reads, transforms, or emits. It can make precise guarantees about credentials it resolves itself and the environment it constructs.

## Decision

1. **Configuration stores references, never credential values.** Only reviewed reference forms from the configuration schema are accepted. Literal secrets in global or project configuration are refused.

2. **A credential reference is bound to one trusted backend declaration.** Project configuration and project roles cannot name, override, inherit, or interpolate it. Cowork never moves a credential from one CLI descriptor or endpoint provider to another because names or protocols look similar.

3. **Credential values are resolved at the last responsible moment.** A CLI credential is resolved when constructing that dispatch's child environment. An endpoint credential is resolved immediately before the first request and remains fixed for that dispatch. A follow-up is a new dispatch and resolves its credential afresh.

4. **Secrets enter only reviewed sinks.** Endpoint credentials may populate only the authentication fields defined by the selected dialect. CLI credentials may populate only explicitly approved child-environment keys. They are never expanded into executable paths, argv, tasks, role text, workspace paths, profile names, URLs, persisted configuration snapshots, or diagnostics.

5. **CLI environments are constructed rather than inherited wholesale.** Cowork starts from a documented allow-list of account and operating-system values captured at startup, supplies protected identity values itself, and adds only entries declared in trusted global configuration. Environment-reference values are resolved explicitly; undeclared host variables do not leak into a child by accident.

6. **Execution-sensitive keys are not configurable.** A descriptor or role cannot set or replace `COWORK_*`, dynamic-loader variables such as `DYLD_*` or `LD_*`, process identity values, `HOME`, `PATH`, `USER`, `LANG`, or shell-startup variables. Where a CLI needs those ordinary account values, cowork supplies its reviewed baseline rather than accepting backend-specific replacements.

7. **Known credential bytes are redacted at cowork-owned output boundaries.** Before cowork persists a record, diagnostic, or retained transcript entry, it replaces an exact occurrence of a credential value it resolved with an explicit redaction marker and records that redaction occurred. It never logs the value in order to prove redaction.

8. **The redaction claim is deliberately limited.** Cowork does not claim to recognise an unrelated repository secret, an encoded or transformed credential, a substring too short to redact safely, or secret material read directly by a same-UID CLI. [ADR 002](002-define-the-local-single-user-threat-model.md) owns that adversary boundary.

9. **Credential absence and rejection are distinct observations.** A missing reference fails before launch or request disclosure. A provider's authentication rejection is preserved as a provider/protocol observation after safe redaction. Neither is replaced with a generic worker failure.

10. **Credential values do not affect stable identity.** Backend identifiers, configuration digests, capability rows, continuation fingerprints, and cache keys include the credential reference identity where needed, never its resolved value.

## Consequences

- A cloned repository cannot redirect a named credential or place one on a command line.
- CLI agents may need explicit environment entries that they previously received accidentally from the host.
- Cowork can make strong claims about credentials it resolved, but not about every secret a trusted same-UID worker can reach.
- Restarting or following up may pick up a rotated credential without changing the backend identifier.
- Redaction modifies retained evidence visibly instead of pretending the original bytes were preserved.

## Confirmation

The decision is confirmed when literal secrets and protected environment overrides are rejected, a task cannot place a secret in argv, a missing credential stops before task disclosure, known credential bytes do not appear in records or output storage, and follow-up resolves a rotated credential as a new dispatch.

## Provenance

Split from credential, environment, and redaction material previously scattered across recut ADRs 002, 004, 005, 006, and 007, originating mainly in original ADRs 005 and 007.
