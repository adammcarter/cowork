# ADR 012: Select visible backends with project profiles

## Status

Accepted — 2026-08-01

## Purpose

Let a project narrow the user's globally authorised backends by selecting named profiles whose union controls capability visibility and dispatch authorisation.

## Context

A user may configure local endpoints, hosted endpoints, and several CLI agents but want a particular project to expose only a subset—for example, only backends suitable for source code or only local backends. A profile must constrain choice without becoming a ranking, fallback order, or place where an untrusted repository can define new authority.

The original profile rule applied only to providers and allowed project-defined providers to bypass the mask. V1's feature is broader—profiles group backends—and its trust boundary is stricter.

## Decision

1. **Profiles are defined only in trusted global configuration.** A profile is a named allow-list of global backend selectors.

2. **Profiles cover both transport families.** A member may select:

   - an exact CLI backend;
   - an entire endpoint provider, meaning all models currently discovered from it; or
   - an exact provider/model backend.

3. **A project selects profiles through `./cowork.toml`, and that selection binds to its project context.** Every client using that context sees the same selected set; a station serving several projects keeps their selections separate. The visible backend set is the deduplicated union of all selected profile members after live endpoint discovery. Profile names are a set; duplicates are refused rather than used to imply weight or order.

4. **Absent and empty selection are different.** When the project file has no `profiles` key, all globally configured backends are visible. An explicit `profiles = []` exposes none. Selecting one or more profiles narrows the global set; it never expands it.

5. **A profile is an allow-list, not an order.** Member order has no routing meaning. Cowork does not try the first available backend, choose a fallback, balance load, or recommend a member.

6. **Profile filtering binds every relevant surface.** It applies equally to `capabilities`, `dispatch`, `follow_up`, and role tools. A masked backend cannot be reached by naming it directly through another tool.

7. **A follow-up remains subject to the current project selection.** If the predecessor's backend is no longer visible under the active configuration snapshot, `follow_up` is refused rather than bypassing the profile.

8. **Static mistakes fail loading; dynamic absence remains a capability fact.** An unknown selected profile, unknown CLI backend, or undeclared provider in a profile is a configuration error. An exact provider/model selector for a declared provider remains statically valid when that model is not currently discovered and is reported unavailable rather than silently dropped; a provider selector remains valid while its provider is unreachable.

9. **Profiles do not alter backend configuration or capabilities.** They change visibility and authorisation only. They do not add credentials, rewrite URLs, override limits, or claim a capability a backend lacks.

10. **A project selects profiles and does not define them.** Profile membership is global. A project-declared endpoint provider under [ADR 004](004-bound-configuration-authority-by-origin.md) enters the visible set through its own origin, not by joining a global profile, so selecting a profile can never widen what a project reaches. Project-defined profiles, and any shadowing of a global profile name, remain outside v1.

## Consequences

- One project can use only local backends while another sees the user's full set.
- The profile model works uniformly for CLI and endpoint workers.
- Selecting multiple profiles is set union, not a workflow or fallback chain.
- A project can narrow authority but cannot introduce it.
- Dynamic provider membership means a provider-level profile automatically includes newly discovered models.

## Confirmation

This ADR is confirmed when a project selecting a local-only profile cannot dispatch a masked hosted endpoint or CLI by direct name, selecting two profiles produces their union, an explicit empty selection exposes none, and adding a model to an included provider makes it visible without editing the profile.

## Provenance

Re-cut from the profile and masking rules in original ADR 005, corrected to cover all v1 backends and to remove project-defined provider bypasses under [ADR 004](004-bound-configuration-authority-by-origin.md).
