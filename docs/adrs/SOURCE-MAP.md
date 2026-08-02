# Source map

The supplied archive contained ADRs 000–010. This map records where their binding v1 material went, what the final consistency review added, and which accepted material was removed by the supplied feature boundary.

| Recut ADR | Primary source material | Material changed, completed, or deliberately omitted |
|---|---|---|
| 000 | Original 000; core/sugar boundary in 002 | Makes the supplied v1 list binding; removes broader sugar, fleets, standing instructions, worktree lifecycle, concurrency, and public readers |
| 001 | Original 000, 001, 003, 007, 010 | Centralises observation, declaration, configuration assertion, unknown, and orthogonal fault semantics; early-stop feature states omitted |
| 002 | Security assumptions across original 003, 004, 005, 007, 008 | Gives same-UID CLI, untrusted project, endpoint provider, and remote-cancellation claims one threat model |
| 003 | Original 006 and its 007 amendment; endpoint requirements in 001 | Keeps exactly two transports and adds one complete continuation-compatibility fingerprint |
| 004 | Role origin in 002; project provider/credential rules in 005; CLI origin in 007 | Removes project workers and shadowing; project roles require explicit trust; projects select global profiles only |
| 005 | Strict-key, path, role-loading, and configuration behaviour in original 002, 005, 007 | Separates deterministic loading from authority; replaces live role reload with one immutable startup snapshot; distinguishes static validity from live availability |
| 006 | Credential and environment material in original 005 and 007; secret observations in 001 | Gives secret references, approved sinks, child environment construction, and redaction one owner |
| 007 | Original 007; transport rules in 006; child-limit correction in 010 | Removes excluded feature fields; uses a private exec trampoline; adds executable identity revalidation |
| 008 | Provider/model decisions in original 005; endpoint evidence in 001 | Keeps global providers and live discovery; removes project providers; fixes TLS, redirect, and credential binding boundaries |
| 009 | Endpoint loop in original 001 and transport model in 006 | Owns protocol fidelity only; standing instructions omitted; endpoint local authority split into ADR 010 |
| 010 | Endpoint tool loop in original 001; endpoint workspace enforcement in 002 | Makes the code-defined tool set, no host-MCP passthrough, and absence of unrestricted shell explicit |
| 011 | Capability rules in original 000, 001, 005, 006, 007 | Adds per-fact provenance, provider-level discovery failures, live timestamps, and conditional workspace semantics |
| 012 | Profile and masking rules in original 005 | Extends profiles across CLI and endpoint backends; removes project-provider bypass; distinguishes absent from empty selection |
| 013 | Role-as-data and role-tool decisions in original 002 | Removes fleets, backend selection, standing text, worktree provisioning, teardown, and live reload |
| 014 | Workspace material across original 001, 002, 003, 005, 009 | Makes workspace required-but-nullable, pins filesystem identity, distinguishes CLI cwd from endpoint confinement, and excludes worktree lifecycle |
| 015 | Attribution and filtering in original 001 and 003 | Replaces shared unknown grouping with unique server roots and retains the non-authentication boundary |
| 016 | Public tool contract in original 001; role additivity in 002 | Removes `standing`, `on_terminal`, and worker-only declaration tools; uses collision-checked IDs and paged output |
| 017 | Live `send`/`finish`/`cancel` requirements in original 001 plus supervisor ownership in 003 | Adds the previously unstated cross-process control path, operation serialisation, and explicit control faults |
| 018 | Lifecycle in original 001, 003, 008, 010 | Omits `needs_input` and `blocked`; adds queued setup endings, one terminal owner, recovery lease, and terminal-versus-settled distinction |
| 019 | Original 010 and CPU-limit material in 003 | Separates measurable clocks, closes endpoint and caller-input gaps, and excludes concurrency and unvalued rlimits |
| 020 | Transcript/output rules in original 001 and bulk-output separation in 003 | Adds bounded retention, paging, binary handling, explicit loss, and output settlement instead of relying on public event readers |
| 021 | Write-ahead, filesystem, atomic-state, and reconciliation material in original 001 and 003 | Adds generations, locks, durable recovery leases, and flush ordering; removes the public append-only event contract rather than retaining a second purpose |
| 022 | Central containment design in original 003; timeout correction in 010 | Keeps the combined three-mechanism design, narrows `clean`, and removes concurrency, workspace, event, and timing ownership |
| 023 | Language decision in original 004 | Distribution and platform threat assumptions moved to their own owners |
| 024 | Distribution section in original 004 | Keeps prebuilt delivery and host registration; operational commands and paths remain runbook material |

## Original ADR disposition

| Original ADR | Disposition |
|---|---|
| 000 | Split across recut 000 and 001 |
| 001 | Split across 001, 003, 008–011, 015–018, 020, and 021 |
| 002 | Narrowed and split across 000, 004–005, 010, 013, and 014; broad sugar and worktree material removed |
| 003 | Split across 002, 014–015, 017–019, 021, and 022; backend concurrency and optional isolation removed |
| 004 | Split across 002, 023, and 024 |
| 005 | Split across 004–006, 008, 011, and 012; project providers removed |
| 006 | Retained in 003 with endpoint relay detail in 009 |
| 007 | Split across 001, 004–007, and 011 |
| 008 | Public early-stop feature omitted; its declaration-versus-inference distinction informs 001 and 018 |
| 009 | Standing-instruction feature omitted; its delivery, endpoint, and workspace observations inform 001, 009, 014, and 020 |
| 010 | Retained and completed in 019, with lifecycle races in 018 and child execution in 007 |

## Newly explicit decisions

ADRs 005, 006, 010, 017, and 020 are not new product features. They make previously implicit supporting architecture explicit so the accepted v1 features have one owner for configuration consistency, credential flow, endpoint authority, live management routing, and output integrity.
