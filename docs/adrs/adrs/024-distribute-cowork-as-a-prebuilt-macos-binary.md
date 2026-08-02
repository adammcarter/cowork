# ADR 024: Distribute cowork as a prebuilt macOS binary

## Status

Accepted — 2026-08-01

## Purpose

Ship cowork v1 as a prebuilt universal macOS binary and register that binary independently with each supported host CLI rather than compiling during installation.

## Context

Choosing Swift creates a distribution decision: host plugin mechanisms can register an MCP command but should not require every user to install a Swift toolchain and compile the package. Cowork also serves several host CLIs whose configuration mechanisms differ, so installation must place one product while preserving each host's independent registration.

## Decision

1. **The release artefact is a universal macOS executable for arm64 and x86_64, targeting macOS 14 or later.** It is built from a tagged source revision in CI.

2. **Installation places the binary, its trusted data assets, and the station's service configuration; it does not compile.** That includes the per-user LaunchAgent, the station endpoint and credential material, and host registration pointing at the station or its stdio bridge under [ADR 029](029-run-one-resident-cowork-station-per-user.md). Upgrade stops admitting new dispatches, drains or explicitly cancels live work, replaces the binary, and verifies the new build and any store migration before reopening. User configuration, examples, and global roles are installed separately from the immutable executable so upgrades do not overwrite user edits.

3. **Each host CLI is registered independently through its supported MCP mechanism.** Registering cowork for Claude Code, Codex, Copilot, or OpenCode does not make any host a privileged owner of the runtime.

4. **Registration is idempotent and preserves unrelated host configuration.** An installer may update only cowork's own entry and must not replace a host's config file wholesale.

5. **Release identity is single-sourced.** The tag, embedded binary version, published checksum, and release manifest must agree before publication.

6. **Production releases are Developer ID signed and notarised.** A local development build may be ad-hoc signed, but it is not presented as the production artefact. Installation does not silently weaken Gatekeeper for a downloaded production release.

7. **The release includes cryptographic checksums and a manifest.** The installer verifies the downloaded archive before placement. A mismatch aborts without modifying host registration.

8. **A clean-install acceptance test must connect through every supported host available in the test environment.** At minimum it verifies MCP initialisation, the ten core tools, configured role tools, version reporting, and a no-backend fresh state that fails safely rather than guessing an executable.

9. **Build and registration procedure are runbook material.** Exact CI paths, shell commands, host config locations, and rollback steps live outside this ADR and may change without changing the distribution decision.

## Consequences

- Users install by downloading and placing a verified binary rather than compiling Swift.
- Release engineering must maintain signing, notarisation, universal builds, checksums, and per-host registration tests.
- A fresh install has no workers until trusted global configuration declares them.
- The same binary serves every host, reducing divergence between integrations.

## Confirmation

The decision is confirmed when a clean macOS 14+ machine can verify and install the archive without a Swift toolchain, each available host reports cowork connected, the binary's version matches the release tag and manifest, and unrelated host configuration remains unchanged.

## Provenance

Re-cut from the distribution section of original ADR 004. Script paths, host-specific commands, and release-operation detail belong in the installation and release runbooks rather than the ADR set.
