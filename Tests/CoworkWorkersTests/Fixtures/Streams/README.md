# Stream fixtures
Synthetic, minimal transcripts adapted from observed/documented grammars, not paid task recordings.

- Claude: legacy `Sources/CoworkKit/StreamJSONResult.swift:43-65` and real-smoke-2026-09-09.md (PONG and session_id).
- Codex: supplied real smoke and codex-grammar lane transcript (thread.started, item.completed/agent_message, turn.completed).
- Cursor: https://docs.cursor.com/en/cli/reference/output-format (system/init, assistant deltas, tool_call, terminal result).
- Grok: https://github.com/xai-org/grok-build/blob/main/crates/codegen/xai-grok-pager/docs/user-guide/14-headless-mode.md (streaming-messages-json section, result is_error/subtype).
- OpenCode: https://github.com/anomalyco/opencode/blob/dev/packages/opencode/src/cli/cmd/run.ts (emit envelope, text/step_start/step_finish). The owner row requests raw output. Step completion is not a proven whole-turn boundary: tool steps also finish, and idle is consumed by the CLI without a guaranteed stdout event. Preserve raw bytes and top-level sessionID; structured mode explicitly falls back with stream.result.absent. No invented terminal grammar.

Sources checked 2026-09-09. Installed --help snapshots and original source excerpts are in the external class-sweep evidence directory.
