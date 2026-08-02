# ADR 007: Configure CLI workers with declarative descriptors

## Status

Accepted — 2026-08-01

## Purpose

Describe every CLI worker through trusted configuration interpreted by one generic driver, with no built-in agents or configuration-authored verdict logic.

## Context

Hard-coded agent drivers make cowork decide which CLIs are first-class and require a release whenever an agent changes a flag or protocol field. Fully programmable descriptors would solve that but would also let configuration redefine success, interpolate shell commands, or copy credentials implicitly.

The descriptor must open the CLI transport without turning configuration into code.

## Decision

1. **Cowork ships no built-in CLI agents.** Every CLI backend is a trusted global `[cli.<name>]` descriptor. Product examples may provide copyable rows, but no vendor receives hidden defaults or privileges.

2. **One generic interpreter handles every descriptor.** A descriptor may declare only reviewed fields for:

   - the executable path;
   - argument elements;
   - where the task is carried: argument, raw stdin, or a reviewed framed protocol;
   - how workspace and continuation values are supplied;
   - how output and structured results are extracted;
   - which closed verdict strategy is selected;
   - optional live-session protocol and launch arguments; and
   - approved environment references.

3. **Executable invocation is data, not a shell programme.** The executable is an explicit path. Arguments are an array. Substitutions such as task, workspace, and continuation values replace whole argument elements or protocol fields. They are never parsed as command text, concatenated into a shell expression, or evaluated.

4. **Child resource limits use a private cowork exec trampoline, not a shell.** The supervisor spawns the cowork binary in an internal mode that applies the child-only limits and then calls `execve` on the resolved executable with the exact argument array. User task or configuration values are never parsed as programme text.

5. **Verdict rules are closed and named by evidence shape.** Configuration may select reviewed strategies such as `exit_code`, `declared_result`, or `stop_reason`. It cannot define field comparisons, regular expressions that decide success, or arbitrary success values. A new evidence shape requires reviewed code and tests.

6. **Session support is protocol-selected, not vendor-recognised.** A descriptor may select a reviewed session client such as framed JSON, ACP, or MCP and provide the protocol-specific names or arguments it requires. Absence of a session block means `supports_message=unsupported`; an interactive dispatch is refused rather than run one-shot.

7. **Follow-up requires a real continuation mechanism.** A descriptor may name how a continuation handle is obtained and supplied. If the completed dispatch has no valid handle, `follow_up` is refused even if the descriptor generally supports it.

8. **Capability provenance remains visible.** Descriptor-declared session and follow-up support are reported as `configured_unverified` unless the current capability probe itself performs a reviewed handshake. A dispatch that observes a successful handshake or continuation records that observation for that dispatch; it does not silently promote future capability calls. An exit-code verdict remains identified as weaker evidence for every run.

9. **Cowork never copies credentials or agent state because it recognises a binary.** Child environment and credential materialisation are governed only by [ADR 006](006-materialise-credentials-and-worker-environments-explicitly.md); no vendor name activates an implicit file copy, token lookup, or environment grant.

10. **The executable is identity-checked, not merely name-checked.** Snapshot loading resolves the explicit executable path and records its canonical target and filesystem identity. Dispatch re-verifies that identity and executable permission immediately before `execve`; replacement or retargeting requires a server restart and is refused rather than launching a different file under the same descriptor.

11. **The descriptor is snapshotted for the dispatch.** A dispatch record stores its descriptor digest, resolved executable identity, selected protocols, and verdict strategy. An absent, changed, or unlaunchable executable ends with the observed launch failure; cowork does not search `PATH` or try another binary.

12. **The worker's wire is retained separately from its human-readable output.** Parsing a declared result does not destroy stderr, protocol frames, or exit diagnostics needed to explain what happened. [ADR 020](020-capture-and-retain-worker-output-without-silent-loss.md) owns retention and pagination.

## Consequences

- Adding or fixing a CLI backend is a trusted configuration change rather than a cowork release.
- One interpreter becomes safety-critical and must be exhaustively tested against each supported protocol shape.
- A fresh installation dispatches to no CLI until the user declares one.
- Configured capabilities can be truthful without being overstated as proven behaviour.
- The descriptor is intentionally less flexible than a script; unsafe flexibility belongs in an executable the user explicitly chooses, not in cowork's configuration language.

## Confirmation

This ADR is satisfied when adding a new CLI needs no Swift code, no runtime path contains a vendor-specific branch, task text cannot create an extra argument or shell command, and a descriptor cannot author a new definition of success.

## Provenance

Re-cut from original ADR 007, with the transport distinction from original ADR 006 and the child-limit correction from original ADR 010. Descriptor fields carrying standing instructions ([ADR 025](025-deliver-standing-instructions-verbatim-or-refuse.md)) and the early-stop declaration channel ([ADR 026](026-let-a-worker-declare-that-it-stopped-early.md)) are part of v1; an earlier cut of this record removed them and they are restored.
