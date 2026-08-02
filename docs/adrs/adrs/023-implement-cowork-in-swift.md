# ADR 023: Implement cowork in Swift

## Status

Accepted — 2026-08-01

## Purpose

Implement cowork's v1 runtime and role-template layer in Swift using the official Swift MCP SDK and direct POSIX process-control APIs.

## Context

Most cowork operations—JSON, HTTP, file records, and process launch—could be written in several languages. The safety-critical part is local process supervision: descriptor-safe spawning, inherited file descriptors, process groups, signals, rlimits, process-table inspection, atomic filesystem operations, and concurrent ending races.

The maintainer's primary platform and language are Apple platforms and Swift, and macOS provides an ABI-stable Swift runtime.

## Decision

1. **Cowork is one Swift package and one runtime language.** The MCP server, endpoint relay, configuration parser, role renderer, filesystem and output stores, supervisor and control-channel modes, recovery logic, and CLI descriptor interpreter are implemented in Swift.

2. **MCP is served over stdio with the official Swift MCP SDK.** Hosts depend on the MCP contract, not Swift-specific APIs.

3. **Safety-critical operating-system work uses direct reviewed platform interfaces.** Swift code may call POSIX and Darwin APIs for `posix_spawn`, pipes, process groups, signals, `waitpid`, rlimits, file locking, exclusive creation, `fsync`, rename, and process inspection rather than approximating them through shell commands.

4. **The language decision does not make every platform integration portable.** The v1 product target is macOS. POSIX supervision could be ported to Linux; Windows and stronger sandboxing would require separate designs and ADRs.

5. **Role files and configuration remain data.** Choosing Swift does not turn role templates or backend descriptors into executable Swift extensions.

6. **No second runtime is introduced for convenience.** Helper scripts may exist for build, test, release, and installation, but dispatch-time product logic remains in the compiled binary.

## Consequences

- Process and filesystem safety mechanisms are expressed directly in the maintainer's strongest language.
- The product ships as a compiled binary with no Node or Python runtime dependency.
- JSON and template code carry more ceremony than in a scripting language.
- The Swift MCP ecosystem is smaller than TypeScript's and requires stronger local conformance tests.
- Platform ports require deliberate replacements for Darwin-specific behaviour.

## Confirmation

The decision holds while all dispatch-time runtime behaviour is built from one Swift package, MCP interoperability is proven over stdio, and containment acceptance tests exercise real POSIX process behaviour from the shipped binary.

## Provenance

Re-cut from the language decision in original ADR 004. Distribution and supported deployment are owned separately by [ADR 024](024-distribute-cowork-as-a-prebuilt-macos-binary.md) and [ADR 002](002-define-the-local-single-user-threat-model.md).
