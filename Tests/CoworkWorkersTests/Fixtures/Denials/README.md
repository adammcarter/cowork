# Denial fixtures

These are minimal, sanitized stream shapes. No credentials, real shell commands,
private paths or full task output are retained.

## Recorded ordinary failures

`codex-command-failures.jsonl` preserves the event envelope, item ids, status and
exit code of all 22 failed `command_execution` items from dispatch
`d_01HZX3Q5RK000000000000000A`. Commands are replaced with `recorded-command`;
outputs are reduced to harmless source excerpts or neutral placeholders. Empty
output stays empty. The original record had 93 completed command events: 71 with
status completed/exit 0, and 22 with status failed/exit 1–3.

The old classifier matched four outputs: item_9 named `ApprovalPosture.swift`,
item_18 printed the `approval` setting, item_27 printed `FilePermissions.hasACL`,
and item_60 printed the `approval` field. Its case-insensitive substring search
matched these; the other 18 failed-command outputs had none of its seven words.
The second reported dispatch, `d_01HZX3Q5RK000000000000000B`, had four failed
commands; item_11 alone contained those words (`approval`, `denied`).

## Refusal shapes and provenance

`claude-refusal.jsonl` uses the existing captured 2026-09-09 Claude stream-json
shape: assistant tool_use, user tool_result with is_error and matching
`tool_result_meta[].non_execution_kind: permission-rule`, then result with
`permission_denials`. Ids, command and reason are sanitized. The opaque reason
also proves that classification does not depend on English refusal words.
The closing array is authoritative even without a live result or reason.

`codex-refusals.jsonl` and `codex-setup-errors.jsonl` are **source-derived**, not
claimed as live refusal recordings. No refusal was deliberately induced. Checked
against the installed `codex-cli 0.155.1` source tag `rust-v0.155.1`:

- [exec_events.rs](https://github.com/openai/codex/blob/rust-v0.155.1/codex-rs/exec/src/exec_events.rs): command_execution has a distinct declined status.
- [event_processor_with_jsonl_output.rs](https://github.com/openai/codex/blob/rust-v0.155.1/codex-rs/exec/src/event_processor_with_jsonl_output.rs): preserves that status in exec JSONL.
- [tools/events.rs](https://github.com/openai/codex/blob/rust-v0.155.1/codex-rs/core/src/tools/events.rs): executed non-zero exits are failed; Rejected is declined with exit -1 and the backend reason in aggregated_output. It explicitly warns that some setup failures also use Rejected.
- [tools/approvals.rs](https://github.com/openai/codex/blob/rust-v0.155.1/codex-rs/core/src/tools/approvals.rs): user, configuration and automatic review refusal reasons, versus approval-request errors/cancellation.
- [exec_policy.rs](https://github.com/openai/codex/blob/rust-v0.155.1/codex-rs/core/src/exec_policy.rs): policy prompt conflicts and the backtick-command `rejected:` envelope (including custom justifications).
- [tools/sandboxing.rs](https://github.com/openai/codex/blob/rust-v0.155.1/codex-rs/core/src/tools/sandboxing.rs) and [tools/orchestrator.rs](https://github.com/openai/codex/blob/rust-v0.155.1/codex-rs/core/src/tools/orchestrator.rs): sandbox approval and attachment-owned network policy refusals.

The command/reason pairs use harmless `echo hello`. Codex reasons are considered
only inside a declined command_execution, and only recognized refusal forms count;
unknown/setup reasons remain in the transcript. Ordinary failures are kept there
without a new conversation message or monitor warning, matching other ordinary
worker activity.

## Limits of the wire format

Codex also flattens some sandbox execution failures into failed plus command
output, and file-change declined into failed. Those cannot be distinguished from
ordinary failure by this stream, so Cowork does not infer a refusal from their
text. Older streams that lack an explicit refusal status have the same limit.
A future backend change needs an observed/documented signal and fixture; broad
word matching would reintroduce this bug. The classifier recognizes the Claude
and Codex grammars, not arbitrary backend error prose.
