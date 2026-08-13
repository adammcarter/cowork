# Subject ownership

Every architectural question below has one canonical ADR. Other records may depend on or expose the decision, but must not redefine it.

| Subject | Canonical owner | What that owner decides |
|---|---:|---|
| Product purpose and refusal boundary | ADR 000 | What cowork v1 is and which adjacent features it refuses |
| Evidence and truth | ADR 001 | What cowork may claim and how observations, declarations, assertions, and unknowns differ |
| Deployment and adversary assumptions | ADR 002 | Local single-user, same-UID, project, CLI, endpoint, and remote-cancellation boundaries |
| Worker abstraction | ADR 003 | CLI versus endpoint transport, protocols, interactivity, continuation compatibility, and context ownership |
| Configuration authority | ADR 004 | What global, project, and explicitly trusted project-role origins may authorise |
| Configuration loading | ADR 005 | Source discovery, strict schema, deterministic paths, immutable snapshots, and static-versus-live validation |
| Credentials and child environments | ADR 006 | Secret references, approved sinks, environment construction, redaction, and stated limits |
| CLI backend declaration | ADR 007 | Generic descriptors, exact argv invocation, closed verdicts, sessions, executable identity, and no built-ins |
| Endpoint provider declaration | ADR 008 | Provider/model identity, live model discovery, URL/TLS rules, and provider availability |
| Endpoint protocol relay | ADR 009 | Conversation relay, continuations, terminal declarations, native evidence, streaming, and remote cancel limits |
| Endpoint local tool authority | ADR 010 | The closed tool registry, workspace-conditioned authority, validation, and absence of shell or host-MCP passthrough |
| Capability reporting | ADR 011 | Rows, live probes, tri-state facts, provenance, conditional workspace semantics, and neutrality |
| Profile resolution | ADR 012 | Global profile membership, project selection, absent versus empty, union, and enforcement surfaces |
| Roles | ADR 013 | Role data shape, tool naming, slots, deterministic rendering, snapshotting, and one-dispatch expansion |
| Workspace authority | ADR 014 | Required nullable grant, CLI cwd semantics, endpoint confinement, identity pinning, and follow-up inheritance |
| Ownership and lineage | ADR 015 | Owner/parent/root derivation, filtering, fallback identity, and non-authentication boundary |
| Public MCP surface | ADR 016 | The ten core tools, role-tool additivity, IDs, unsupported-operation refusal, and lost-response semantics |
| Live management routing | ADR 017 | The station's single ordering point, the anonymous guardian channel, deduplication, faults, and the wedged-guardian path |
| Lifecycle and ending races | ADR 018 | States, turn versus dispatch ending, follow-up relation, terminal ownership, precedence, and settlement separation |
| Execution bounds | ADR 019 | Idle, turn, input-wait, total, tool-loop, CPU, and wait-call limits plus truthful diagnostics |
| Output retention | ADR 020 | Per-dispatch channels, bounds, paging, ordering claims, binary representation, redaction, and output settlement |
| Durable state and recovery | ADR 021 | Write-ahead records, generations, crash durability, and startup reconciliation |
| Local process containment | ADR 022 | Guardian lifetime, death pipe, process groups, discovery union, signalling, verification, and narrow `clean` |
| Implementation language | ADR 023 | Swift, the Swift MCP SDK, and direct platform interfaces |
| Distribution | ADR 024 | Prebuilt universal macOS release, host registration, signing, notarisation, and release integrity |
| Standing instructions | ADR 025 | Verbatim delivery, per-transport mechanism, refusal by name, file protection, and durable warning |
| Worker-declared early stop | ADR 026 | The `needs_input` and `blocked` declared states, their channel, and their continuation rules |
| Worktree lifecycle | ADR 027 | Provisioning, the declared `on_terminal` teardown command, and the per-state settlement rule |
| Public event readers | ADR 028 | The `watch` and `timeline` reader commands, their defaults, and their honesty rules |
| Process topology and service lifetime | ADR 029 | One resident station per user, guardians, project and client contexts, launchd lifecycle, loopback transport, detached-work lifetime, and version skew |
| Lifecycle event log | ADR 030 | Private cross-dispatch event content, publication, authority, ordering, gaps, rotation and retention |

## Boundary rules

- **Purpose versus evidence:** ADR 000 says cowork reports truth; ADR 001 defines the evidence vocabulary that makes that enforceable.
- **Threat model versus controls:** ADR 002 states whom cowork can and cannot defend against. ADRs 004, 006, 010, 014, 017, 021, and 022 own the corresponding mechanisms.
- **Authority versus loading:** ADR 004 says what an origin may declare. ADR 005 says how those declarations become one deterministic snapshot.
- **Credentials versus backend schemas:** ADR 006 alone owns secret and environment movement. ADRs 007–009 only name where an approved value is consumed.
- **Endpoint wire versus endpoint tools:** ADR 009 owns the provider conversation. ADR 010 owns the local effects a provider may request.
- **Capabilities versus implementation mechanisms:** Backend ADRs define real mechanisms; ADR 011 alone defines what callers are told and with what provenance.
- **Profiles versus trust:** ADR 004 permits only project selection. ADR 012 alone computes and enforces the selected backend set.
- **Workspace versus containment:** ADR 014 owns filesystem authority. ADR 022 owns local process lifetime. Neither implies the other.
- **Tool surface versus control routing:** ADR 016 defines `reply`, `finish`, and `cancel` (ADR 031 names them); ADR 017 decides how those calls reach the live owner.
- **Lifecycle versus clocks:** ADR 019 defines measurements and diagnostics. ADR 018 decides which ending wins.
- **Output versus lifecycle:** ADR 020 decides what evidence is retained and whether it is complete. ADR 018 decides the worker's lifecycle; output loss does not rewrite it.
- **Persistence versus containment:** ADR 021 owns records and recovery ownership. ADR 022 owns which processes are searched, signalled, and verified.
- **The resident service:** ADR 029 owns it, and it supersedes the no-daemon decision in ADR 021 clause 1. A resident per-user station is now accepted; ADRs 017 and 022 still use short-lived per-dispatch supervisors beneath it, and those remain dispatch-owned processes rather than services of their own.
- **Workspace authority versus workspace lifetime:** ADR 014 decides what a workspace grant permits. ADR 027 alone decides whether cowork creates the directory and when it removes it. Provisioning never widens authority.
- **Standing prose versus the wire that carries it:** ADR 025 owns delivery and refusal. ADRs 007 and 009 only name the mechanism their transport offers.
- **Declared states versus the race that settles them:** ADR 026 owns what `needs_input` and `blocked` mean and how they are declared. ADR 018 still decides which terminal claim wins.
- **Readers versus the store they read:** ADR 028 owns the reader commands. ADR 021 owns the storage and keeps its format private, which is what lets the readers change freely.
- **Attribution versus ownership:** ADR 015 owns both, and separates them deliberately — `parent` and `root` are forgeable reporting fields, while tiered ownership is carried by ADR 029's station-issued capability and is not.
- **Topology versus the mechanisms it enables:** ADR 029 decides that one station exists and what a guardian is. ADR 017 decides how management reaches a guardian; ADR 021 decides what is persisted; ADR 022 decides what is contained. None redefines the others.
- **Current state versus history:** ADR 021 owns the authoritative record — what a dispatch *is*. ADR 030 owns the retained publication order — what was observed. ADR 028 owns how both are presented. ADR 020 owns per-dispatch worker evidence. Four different questions, four owners.
