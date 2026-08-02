# ADR 005: Load configuration as a strict immutable snapshot

## Status

Accepted — 2026-08-01

## Purpose

Parse all configuration and role data deterministically at server startup, reject ambiguity, and use the resulting immutable snapshot for discovery and dispatch.

## Context

Cowork advertises backend capabilities and role tools before an orchestrator invokes them. If files can change between `tools/list` and `dispatch`, the caller may select one thing while cowork runs another. Lenient parsing creates the same problem: a misspelled key can silently fall through to a default and launch a worker with different authority or protocol semantics.

Configuration also combines static declarations with live facts. A provider and profile can be valid while the provider is temporarily unreachable or a named model is not currently loaded. Static validation must therefore be strict without pretending that network state is configuration syntax.

## Decision

1. **The startup input set is explicit.** Cowork reads:

   - `~/.cowork/config.toml` as trusted global configuration;
   - `./cowork.toml` in the MCP server's canonical startup directory, when present, as untrusted project selection; and
   - global roles plus only those project-role directories explicitly authorised by [ADR 004](004-bound-configuration-authority-by-origin.md).

   V1 does not search parent directories for another project file and does not merge additional implicit locations.

2. **All static input is parsed before cowork advertises tools or accepts a dispatch.** A global configuration error prevents server initialisation. An invalid project file prevents cowork from serving that project; cowork does not ignore it and continue with broader global authority.

3. **The schema is closed.** Unknown keys, duplicate tables or identifiers, unsupported protocol names, malformed templates, unresolved role placeholders, invalid path forms, and incoherent limits are errors naming the source file, table, and key. No misspelling is ignored and no removed field falls through to a default.

4. **Static validity and live availability are separate.** Configuration loading verifies that profile members refer to a declared CLI backend or provider and that exact provider/model selectors are syntactically valid for a declared provider. It does not require a provider to be reachable or an exact model to be currently discovered. Those facts are reported by `capabilities` and revalidated by `dispatch`.

5. **Paths are resolved deterministically.** Tilde expansion uses the current account's home directory. Relative paths are resolved relative to the file that contains them unless a field's reference schema says otherwise. Paths used for trust or executable identity are canonicalised before comparison. Duplicate canonical paths are refused.

6. **Trusted global inputs must remain user-controlled.** The global configuration and global role files must be owned by the current UID and must not be group- or world-writable. Cowork opens and validates them without following an unreviewed final symlink. A path or identity change during loading fails the snapshot.

7. **One station epoch uses one immutable global snapshot, plus one immutable snapshot per project context.** The station's own working directory names no project, so a project context under [ADR 029](029-run-one-resident-cowork-station-per-user.md) carries its own configuration, profiles, providers and roles. A context's snapshot is complete before its `tools/list` is served, and a request never drifts between contexts. Within one context the old rule is unchanged: Cowork stores parsed configuration and roles in memory, computes a digest over their canonical non-secret representation, and uses that same snapshot for `tools/list`, `capabilities`, role invocation, and every dispatch accepted by that server. File edits take effect only after restart.

8. **Dispatches retain the snapshot evidence needed for later explanation.** Each record stores the snapshot digest plus the selected backend, role, profile-selection, protocol, and limit digests. Credential values are never part of a digest or persisted snapshot.

9. **Absent and explicit values remain distinct.** In particular, no project `profiles` key means “use all globally authorised backends”, while `profiles = []` means “expose no backends”. The parser does not collapse either case into a default. [ADR 012](012-select-visible-backends-with-project-profiles.md) owns the resulting set semantics.

10. **Exact TOML and role schemas are versioned reference artefacts.** This ADR owns strictness, source discovery, and snapshot behaviour; field spelling and encoding live in machine-tested configuration documentation.

## Consequences

- Discovery and invocation cannot observe different role or backend definitions within one server process.
- Configuration changes require restarting the host's MCP server.
- A malformed project can deny cowork service for that project, but it cannot cause cowork to fall back to a broader authority set.
- Temporarily unavailable endpoint models do not make an otherwise valid global configuration impossible to load.
- Tests can pin one canonical digest and prove exactly which declarations governed a dispatch.

## Confirmation

The decision is confirmed when an unknown key blocks startup, an edit after `tools/list` has no effect before restart, a provider outage does not become a syntax error, absent and empty profile selections produce different sets, and a dispatch record names the exact non-secret snapshot that authorised it.

## Provenance

Split from strict-key, path-resolution, ownership, and snapshot material previously carried in recut ADR 004, drawing primarily on original ADRs 002, 005, and 007. It closes the original live-role-reload race by choosing startup snapshots for v1.
