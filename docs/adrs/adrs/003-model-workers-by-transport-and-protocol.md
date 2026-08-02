# ADR 003: Model workers by transport and protocol

## Status

Accepted — 2026-08-01

## Purpose

Model every worker by how cowork communicates with it and by the protocol spoken over that transport, never by vendor or physical location.

## Context

Cowork reaches two fundamentally different things: a local child process with stdin and stdout, and an HTTP endpoint. “Local versus remote” is not the useful split because a model on the same machine and a hosted model can speak the same HTTP protocol. Vendor names are not the useful split because different tools can speak the same protocol and one vendor can change its wire independently of cowork.

The abstraction must follow the mechanism that changes cowork's code while preserving capability differences rather than pretending all workers behave alike.

## Decision

1. **Cowork has exactly two v1 transport families:**

   - `cli` — cowork spawns a local process and communicates through process arguments, stdin, stdout, stderr, or a configured session protocol;
   - `endpoint` — cowork sends HTTP requests to a configured endpoint and runs the protocol's request/tool/response loop.

2. **A protocol or dialect defines the wire within a transport.** CLI descriptors select task-input, result, verdict, and optional session protocols. Endpoint providers select a reviewed HTTP dialect that owns request shape, response shape, authentication header shape, model discovery, and resource paths.

3. **Vendor identity does not branch runtime code.** No runtime type, verdict, diagnostic, or privilege is named after Claude, Codex, Copilot, OpenCode, Ollama, or another vendor. Worked examples may name products; the runtime recognises only configured transports and protocols.

4. **Local versus hosted is configuration, not architecture.** A loopback URL, LAN URL, and public HTTPS URL use the same endpoint transport. Credential presence is independent of location.

5. **Interactivity is an orthogonal capability.** A CLI or endpoint may or may not support a live `send`/`finish` conversation. A transport does not imply that capability, and cowork never silently degrades an interactive request to one-shot execution.

6. **Follow-up is also an orthogonal capability.** It requires a continuation handle or protocol mechanism that survives the preceding dispatch. Every continuation-capable backend exposes a compatibility fingerprint over the non-secret identity that will interpret the handle: backend identifier, transport, protocol or dialect version, handle namespace, credential-reference identity, and either endpoint authority plus model and endpoint-tool registry version, or CLI executable identity plus continuation scheme. Resolved credential bytes, ordinary timeout settings, and output page limits are excluded. A new dispatch may consume a handle only when its current fingerprint exactly matches the predecessor's and its inherited workspace identity still validates. A backend without a real handle reports `unsupported`; cowork does not fake follow-up by concatenating old prose into a new unrelated request.

7. **The two transports own context differently.** A CLI agent or harness owns its own context and compaction. For an endpoint, cowork owns only the message list needed to speak the configured protocol and does not compact, summarise, or optimise it.

8. **Transport choice is explicit and immutable for a dispatch.** A dispatch records the resolved backend, transport, protocol, configuration snapshot digest, continuation-compatibility fingerprint, and capability facts used at start. It never moves to another backend after failure. Continuation handles are opaque private state: they are stored in protected dispatch data, never returned by `status` or `output`, and never written to shared status records or diagnostic history.

## Consequences

- Adding a vendor that speaks an existing protocol is configuration rather than a release.
- Adding a genuinely new wire requires one reviewed protocol implementation, not a new worker category.
- Capability reports must expose real differences in messaging, follow-up, workspace semantics, and evidence strength.
- Endpoint and CLI implementations remain separate where their mechanics genuinely differ.

## Confirmation

The decision holds when runtime branching is on `cli` versus `endpoint` and on reviewed protocol identifiers, with no vendor-specific behaviour or local-versus-remote execution path.

## Provenance

Re-cut from original ADR 006 and its amendment in original ADR 007, plus the faithful endpoint-client requirements embedded in original ADR 001.
