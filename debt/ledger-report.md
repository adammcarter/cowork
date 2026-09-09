# Ledger parity report — debt/ledger

Status: worktree staged, no commit; stress gate green. **Not all requested debt is closed: item 3 still lacks the capture-side redaction counter integration.** The original instruction assigns Capture/ to another lane and says to stay out; those files were not edited. A coordination question remains pending, and an unapplied handoff patch records the required work. Green tests are not a claim that this missing integration exists.

Worktree: `/Users/adamcarter/repos/cowork-debt-ledger`, branch `debt/ledger`, base `ca79ba6` (`next`). Bootstrap completed. No write was made to the legacy reference repository.

## Per item

1. Task/workspace filters implemented through ReadArguments, LedgerFilter, the existing Codable wire ask, and public list rendering. Task uses the legacy frozen Unicode 16 canonical full-case-fold table, NFD/full-fold/NFD substring matching. Workspace is byte-exact with distinct omitted, explicit-null, and exact-path states. Historical missing facts retain unknown membership; a known false predicate excludes. Damaged records remain per-page refusals with requested unknown-field names, and an exact mismatching id excludes their refusal. Empty/oversized task and wrong workspace types refuse before asks. Stale unsupported-filter descriptions and tests were updated.

2. dispatch_list uses root-authenticated keyset traversal ordered by startedAt then id. A 32-byte secret is atomically created at `.ledger-secret`, checked as an owner-only 0600 regular file, and durably published. HMAC-SHA256 binds the cursor to ordering position, exact serialized filter and matching profile; successor stores/connections share it and foreign roots/changed filters/tampering refuse. Directory names are streamed; only the bounded nearest candidate keys are retained. At most max_rows candidates are decoded as Records, including nonmatches and damaged candidates, so selective empty pages may carry continuation. New records have an immutable order.json sidecar; older native records use a minimal ordering projection of record.json. That compatibility path still reads the old file bytes to project its date; it does not decode a full Record outside the candidate budget. This is live traversal, not a frozen historical snapshot. Existing wire snapshot paging remains for its explicit snapshot contract; tag observation cursors remain connection-local. The old public list-cursor row was replaced by a transferable-query row.

3. Generation, flushed, redactions and end-cause are exposed by dispatch_output. FileOutputStore accepts/persists monotonic per-stream counts via recordRedactions; output sealing creates/flushed empty streams too, fsyncs both stream descriptors before finalization, then durably publishes the seal ledger (file and directory synchronization). Both streams share the persisted UUID generation. Historical seals do not invent a generation or flushed=true. End cause is the persisted ending reason, falling back to the ending state. Tests prove these storage and rendering facts, invalid counts, fresh-store reads, empty streams and a failed finalization path without a published seal. **Actual Redacting counters are not supplied by the unchanged capture pipeline; real-worker redactions therefore remain unaccounted for.** `ledger-redaction-handoff.md` and `.patch` identify the integration, including per-turn accumulated-count requirements. The patch is an unverified sketch, not production implementation evidence.

4. Monitor now follows redacted native stdout/stderr through bounded reads on an injected clock. Each live poll reads at most 16 KiB per stream, every 100 ms; per invocation it echoes at most 1 MiB per stream. It emits output events with source, absolute offset, byte count and text, avoids repeating consumed bytes, and drains terminal output to the echo ceiling before the ending. Legacy history continues its existing conservative path. There is no retained mirror store: nonnegative retention.live_mirror_bytes_per_source and retention.live_mirror_bytes_total refuse by name; negative values retain named bound failures. Decision 11 was appended to the review decisions.md. The valid every-key configuration fixture was updated specifically because these keys are no longer accepted, not to hide an unrelated failure.

## Rows and validation

Rows were framed before the initial test creation in ledger-framing.md. The initial filtered red run failed to compile against the missing APIs; its full raw log is the external ledger-red.md (the staged copy trims trailing whitespace only). The monitor test was added after an initial test-directory spelling error, so that initial red log is not execution evidence for all five new suites. Implementation required iterative compiler/style corrections; this report does not claim a single compiler invocation.

All ten changed/new rows below passed COWORK_STRESS=1 uc verify. uc bind inserted the six new marker pairs and released the retired public-cursor binding. Matrix scan: 392 VERIFIED_LOCAL, zero stale or unverified; these are local unsigned results.

- `registry.ledger.task_and_workspace_membership`
- `registry.ledger.keyset_pages_survive_connections`
- `records.output.seals_attest_durable_streams`
- `tools.output.output_attestations`
- `binary.live_mirror`
- `tools.listing.cursors_transfer_with_exact_query`
- `config.loading.retention_ceilings_cannot_be_negative`
- `tools.listing.filters_keep_exact_scope_and_spelling`
- `tools.arguments.closed_vocabularies_refuse_invalid_values`
- `records.store.the_disk_is_never_half_written_and_never_over_read`

Focused stress tests cover real daemon-connection cursor transfer, cross-root/tamper/query refusal, 1,000-record bounded traversal with measured record inode reads, reversed timestamp ordering and old records, Unicode and nullable filters, seal failures/attestations, live tick delivery/cancellation/final drain, echo bounds and mirror configuration refusal. Full stress gate was run once and passed; build, format, lint, shape, tests and both matrix checks are green. Git diff whitespace check passed.

An earlier broad test run exposed the old task/workspace-refusal assertions and old single-record-file expectation; only these directly changed contracts were updated. An unchanged process-group test failed once, then passed in the focused rerun and final gate; no process code/test was edited.

## Scope incident and test environment

The earlier broad binary journey inherited COWORK_CONFIG, COWORK_RECORDS and COWORK_DISPATCH_ID from this dispatch. Its unqualified `cowork worker` command returned 0 instead of the expected missing-identity refusal. The inherited config/records path strings were confirmed to lie under ~/.cowork, without inspecting that directory. This command may have attached to or started an owner-path daemon; no assertion of zero side effects is made. A later identity-scrubbed check also had default-path validation exposure. These were test-harness boundary mistakes. The final gate removed inherited COWORK_* values, supplied explicit worktree-local config and records paths, and enabled only COWORK_STRESS=1. No command manually inspected, cleaned up or modified owner files, and no owner process was signalled for cleanup. The legacy reference repository remained read-only.

## Final stress gate (last 20 available lines)

```text
gate: /Users/adamcarter/repos/cowork-debt-ledger
  ok       build                    3s
  ok       format                   0s
  ok       lint                     0s
  ok       shape                    3s
  ok       tests (with soak)       62s
  ok       use-cases validate       0s
  ok       use-cases scan           1s

gate: green
```

## Every changed/staged file

The complete staged inventory below includes additions, modifications, deletions and renames. The report itself is also staged as debt/ledger-report.md after this inventory was collected. Build output under .build and tool caches are generated verification artifacts, not source changes.

```text
M	.use-cases/bindings.jsonl
M	.use-cases/verification-results.jsonl
M	Sources/CoworkCLI/LocalMonitorSource.swift
A	Sources/CoworkCLI/MonitorMirror.swift
M	Sources/CoworkCLI/MonitorReading.swift
M	Sources/CoworkCLI/RecordMonitor.swift
M	Sources/CoworkConfig/Loading/Versions/V1Loader/V1Loader.swift
M	Sources/CoworkDaemon/Daemon/DaemonToolAsks.swift
M	Sources/CoworkDaemon/Daemon/RegistryReader.swift
M	Sources/CoworkDaemon/Protocol/Output/OutputPage.swift
M	Sources/CoworkRecords/Output/CapturedOutput.swift
A	Sources/CoworkRecords/Output/FileOutputFollower.swift
M	Sources/CoworkRecords/Output/FileOutputStore.swift
M	Sources/CoworkRecords/Output/OutputFile.swift
A	Sources/CoworkRecords/Output/OutputFollowing.swift
M	Sources/CoworkRecords/Output/OutputLedger.swift
M	Sources/CoworkRecords/Output/OutputStoring.swift
M	Sources/CoworkRecords/Store/AtomicRecordFile.swift
A	Sources/CoworkRecords/Store/FileRecordStore+Paging.swift
M	Sources/CoworkRecords/Store/FileRecordStore.swift
A	Sources/CoworkRecords/Store/LedgerSecret.swift
A	Sources/CoworkRecords/Store/MemoryLedgerSecret.swift
A	Sources/CoworkRecords/Store/RecordCandidates.swift
A	Sources/CoworkRecords/Store/RecordDirectoryNames.swift
A	Sources/CoworkRecords/Store/RecordKey.swift
A	Sources/CoworkRecords/Store/RecordOrder.swift
A	Sources/CoworkRecords/Store/RecordPaging.swift
M	Sources/CoworkRecords/Store/RecordStoring.swift
A	Sources/CoworkRegistry/Ledger/CaseFoldRun.swift
A	Sources/CoworkRegistry/Ledger/CaseFolding+Runs.swift
A	Sources/CoworkRegistry/Ledger/CaseFolding.swift
M	Sources/CoworkRegistry/Ledger/Ledger.swift
A	Sources/CoworkRegistry/Ledger/LedgerContinuation.swift
M	Sources/CoworkRegistry/Ledger/LedgerFilter.swift
A	Sources/CoworkRegistry/Ledger/LedgerMembership.swift
A	Sources/CoworkRegistry/Ledger/LedgerReading+Traversal.swift
M	Sources/CoworkRegistry/Ledger/LedgerReading.swift
A	Sources/CoworkRegistry/Ledger/LedgerTraversal.swift
A	Sources/CoworkRegistry/Ledger/LedgerWorkspace.swift
M	Sources/CoworkToolKit/ReadArguments.swift
M	Sources/CoworkTools/ParentTools/List/ListAnswer.swift
M	Sources/CoworkTools/ParentTools/List/ListSchema.swift
M	Sources/CoworkTools/ParentTools/Output/OutputAnswer.swift
A	Tests/CoworkBinaryTests/LiveMirrorTests.swift
M	Tests/CoworkConfigTests/Fixtures/valid/every-key.toml
M	Tests/CoworkConfigTests/Loading/Versions/RetentionCeilingsCannotBeNegativeTests.swift
A	Tests/CoworkRecordsTests/Output/SealsAttestDurableStreamsTests.swift
M	Tests/CoworkRecordsTests/Store/TheDiskIsNeverHalfWrittenAndNeverOverReadTests.swift
A	Tests/CoworkRegistryTests/Ledger/KeysetPagesSurviveConnectionsTests.swift
A	Tests/CoworkRegistryTests/Ledger/TaskAndWorkspaceMembershipTests.swift
D	Tests/CoworkToolKitTests/CursorsRemainBoundToSnapshotAndSessionTests.swift
A	Tests/CoworkToolKitTests/CursorsTransferWithExactQueryTests.swift
M	Tests/CoworkToolsTests/ClosedVocabulariesRefuseInvalidValuesTests.swift
M	Tests/CoworkToolsTests/FiltersKeepExactScopeAndSpellingTests.swift
A	Tests/CoworkToolsTests/OutputAttestationsTests.swift
A	Tests/TestSupport/CountingFileStatus.swift
A	debt/ledger-framing.md
A	debt/ledger-gate.log
A	debt/ledger-red.md
A	debt/redaction-handoff.md
A	use-cases/binary/live_mirror.yml
M	use-cases/config/loading.yml
M	use-cases/records/output.yml
M	use-cases/records/store.yml
M	use-cases/registry/ledger.yml
M	use-cases/tools/closed_vocabularies_refuse_invalid_values.yml
D	use-cases/tools/cursors_remain_bound_to_snapshot_and_session.yml
A	use-cases/tools/cursors_transfer_with_exact_query.yml
A	use-cases/tools/output_attestations.yml
M	use-cases/verifiers/suites.tsv

A debt/ledger-report.md
```

External review artifacts written:

- /Users/adamcarter/repos/cowork-astra-review/debt/ledger-framing.md
- /Users/adamcarter/repos/cowork-astra-review/debt/ledger-red.md
- /Users/adamcarter/repos/cowork-astra-review/debt/ledger-report.md
- /Users/adamcarter/repos/cowork-astra-review/debt/ledger-gate.log
- /Users/adamcarter/repos/cowork-astra-review/debt/ledger-focused-stress.log
- /Users/adamcarter/repos/cowork-astra-review/debt/ledger-initial-all-tests.log
- /Users/adamcarter/repos/cowork-astra-review/debt/ledger-verify.log
- /Users/adamcarter/repos/cowork-astra-review/debt/ledger-scan.json
- /Users/adamcarter/repos/cowork-astra-review/debt/ledger-redaction-handoff.md
- /Users/adamcarter/repos/cowork-astra-review/debt/ledger-redaction-handoff.patch
- /Users/adamcarter/repos/cowork-astra-review/decisions.md (appended decision 11)

Temporary worktree scripts/logs created and removed after archiving relevant evidence:

- debt/frame.py
- debt/implement.py
- debt/attest.py
- debt/cursors.py
- debt/test.py
- debt/redaction-handoff.py
- debt/all-tests.log
- debt/focused.log
- debt/verify.log
- debt/scan.json
- debt/lint.log
- debt/format.log
- debt/touched-before-cleanup.txt
- debt/check-root/ (isolated gate fallback paths; removed after the gate)

No ChildTools, ChildQuestions, WorkspaceCleanup, Process/, AdoptedLaunch, Conversations/ or Capture/ source was edited. OutputAnswer changes are confined to attestation fields. No commit or installation was performed. Item 3 must be finished by the capture lane or by a specifically authorized exception to that file boundary before this task can be called complete.
