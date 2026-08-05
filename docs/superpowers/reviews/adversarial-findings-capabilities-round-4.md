# Adversarial Findings

## Summary
BUILDABLE. The frozen design is sound provided the last-line spawn guard is a typed, non-crashing failure and the red station proves it independently of the configuration reader against the real `posix_spawn` path.

## Findings
None

## Survived
### Closing decisions

**1. Spawn-seam failure shape**

Use a named typed failure, not a process precondition.

There are two externally different situations:

- **Normal configuration path:** the reader rejects an unresolved bare name or any remaining relative process image before a dispatch is accepted.
- **Defence-in-depth guard reached after admission:** the spawn seam returns `invalidProcessImagePath` or equivalent. If a durable dispatch record already exists, this becomes a launch/setup failure with invariant-violation provenance; it must not masquerade as worker failure and must not crash the resident server.

A release-build precondition would let one stale snapshot, internal constructor, restored object, or future regression kill the station and deny service. The invariant should still be loud in development: an assertion, fault log, or invariant counter may accompany the typed failure, but the runtime response remains controlled.

The guard must run before the call to `posix_spawn`. Since spawn file actions—including the workspace `fchdir`—take effect only inside that call, refusing before the syscall proves that the child cwd was never changed and no workspace-relative image was resolved.

**2. Other path-bearing spawn surfaces**

The process image is the confirmed live defect. The current spawn implementation still requires a path-consumer audit before green:

- `posix_spawn_file_actions_addopen` and any other file action accepting a pathname: require an absolute path or replace it with a parent-opened file descriptor.
- Workspace: deliberately caller-selected; opening it as a directory FD and using `fchdir` is the intended mechanism.
- `dup2`, `close`, signal masks, signal dispositions, process groups, and ordinary spawn attributes: descriptor/numeric state, not pathname resolution.
- Ordinary `argv`: opaque by design. Relative arguments may intentionally be interpreted by the backend against the workspace and must not be absolutised.
- Standing file: safe only if cowork resolves/opens it under its documented stable base before spawn, or passes content/an FD. If the child receives a relative pathname and opens it after `fchdir`, the workspace can capture it.
- Isolation setting: safe if it is a closed enum. If it names a wrapper executable, helper, profile, entitlement file, policy file, or other path, apply the process-image/file-action rule to that component.
- Constructed environment: separately audit loader-affecting variables such as `DYLD_*`, interpreter variables, and any configurable path-like values. Fixing `PATH` does not by itself prevent a child loader from being redirected if those variables are admitted.

No assertion that the image path is the only path-bearing surface is justified without reading the actual file-action builder, standing-file path, isolation implementation, and environment admission code.

**3. Independent proof of layer two**

A direct `Invocation` unit test is necessary but not sufficient by itself. The independent proof needs two levels:

- **Seam test:** construct an invocation/snapshot directly below the reader with `executable = "claude"` and `executable = "./claude"`. Inject a spawn-syscall spy. Assert the typed guard failure, zero `posix_spawn` calls, and no terminal/worker side effects.
- **Real exploit regression:** create a workspace containing an executable named `claude` that writes a sentinel file; bypass the reader and drive the real spawn seam. Assert the named failure, no sentinel, no child, and no spawn syscall success.

This proves placement. A test that merely calls a helper such as `validateAbsolutePath` proves only that the helper exists; it does not prove every real spawn path invokes it before the kernel.

### Definitive red-test matrix

1. **Accepted absolute executable.** An absolute CLI process-image path enters the snapshot unchanged as the frozen launch pathname, subject to the existing supported tilde-expansion and validation rules.

2. **Bare-name resolution source.** A bare executable name is resolved only against the fixed reviewed child PATH, never the server environment, login shell, user shell, `which`, Homebrew shell setup, workspace, or current directory.

3. **Operator-only command refused.** A command resolvable in the operator’s shell but absent from the reviewed child PATH is rejected by configuration.

4. **Reviewed-PATH order.** When the same bare name is admissible in several reviewed directories, the documented first admissible candidate wins deterministically.

5. **Absent-first candidate.** An absent candidate in an earlier reviewed directory does not prevent selection of an admissible candidate later in PATH.

6. **Non-executable-first semantics.** Pin whether an earlier non-executable file is skipped or causes rejection; the test must match the one documented resolver rule.

7. **Directory-first semantics.** Pin whether an earlier directory with the executable name is skipped or causes rejection.

8. **Broken-symlink-first semantics.** Pin whether an earlier broken symlink is skipped or causes rejection.

9. **Permission-error precedence.** An unreadable/search-denied PATH directory produces the documented bounded rejection/evidence rather than silently changing resolution order.

10. **Original and resolved values separated.** The snapshot retains the configured spelling for diagnostics and the frozen absolute launch pathname for dispatch; neither is substituted for the other.

11. **Bare name never survives admission.** No accepted CLI snapshot contains an unresolved bare executable.

12. **Relative slash path refused.** `./agent`, `tools/agent`, `../bin/agent`, and every other non-absolute value containing a slash are rejected because no stable base exists.

13. **Tilde expansion boundary.** A supported `~/…` form is expanded before absolute-path admission; malformed tilde forms and expansions that remain non-absolute are refused.

14. **Empty process image refused.** Empty and whitespace-only executable values do not reach resolution or spawn.

15. **Absolute lexical invariant.** Every accepted CLI launch pathname satisfies the platform’s absolute-path test; no later component reinterprets it relative to cwd.

16. **Dispatch uses frozen path.** Dispatch passes the snapshot’s frozen absolute pathname to `posix_spawn`, not the original bare spelling and not a second PATH search.

17. **No `posix_spawnp`.** The launch path remains explicit; no fallback introduces PATH search at spawn time.

18. **No second resolver.** Capabilities and dispatch do not independently resolve the configured spelling.

19. **Metadata checks target frozen pathname.** `candidate_by_metadata` and `unavailable(reason)` are observations about the exact absolute pathname stored in the snapshot.

20. **Pathname—not-file—wording.** Real-wire text never says “exact file,” “same binary,” or equivalent; it says the snapshot pathname and point-in-time metadata evidence.

21. **Replacement race remains honest.** Replace the file after configuration/capabilities and before dispatch; the response never claimed byte or inode identity.

22. **Symlink-retarget race remains honest.** Retarget an accepted absolute symlink between observation and spawn; no evidence field overclaims the eventual target.

23. **Configuration rejection is snapshot-relative.** Installing a previously absent bare command does not re-admit the already-loaded snapshot.

24. **Reload re-evaluates admission.** After explicit configuration reload/restart, the newly installed reviewed-PATH executable may become accepted and receives a new snapshot revision.

25. **Capabilities never overrides rejection.** A backend in `unrunnableBackends` remains `configuration: rejected(reason)` even if a later fresh stat would look favourable.

26. **Rejection reason preserved.** Capabilities reports the configuration reader’s bounded, escaped rejection reason without recomputing a competing reason.

27. **Accepted-target disappearance.** If a frozen accepted pathname disappears after load, configuration remains accepted for that snapshot while launch preflight reports `unavailable(absent)`.

28. **Accepted-target chmod.** If execute metadata is removed after load, configuration remains accepted while launch preflight reports the corresponding point-in-time unavailability.

29. **Spawn-seam direct relative injection.** Construct a launch invocation below the reader with `claude`; receive the named invariant failure.

30. **Spawn-seam direct slash-relative injection.** Construct one with `./claude` or `tools/claude`; receive the same class of named failure.

31. **Spawn-seam guard before syscall.** A syscall spy proves zero `posix_spawn` invocations for every non-absolute image.

32. **Workspace-capture exploit regression.** Plant executable `claude` in the workspace, bypass the reader, invoke the real seam, and prove no sentinel file, child output, or exit status from the impostor.

33. **No station crash.** The direct invariant violation returns a controlled failure and leaves the resident server able to answer a subsequent valid request.

34. **Development loudness.** Debug/test builds record the invariant breach through the chosen assertion/fault mechanism without changing release behaviour into a crash.

35. **Failure before child side effects.** No child is created, no worker receives task content, and no inherited control channel is consumed when the guard refuses.

36. **Durable-record semantics pinned.** If the guard can be reached after a dispatch record exists, the record ends through the defined launch/setup-failure path with invariant provenance; it is not left `launching`, and it is not reported as backend execution failure.

37. **Public-path refusal pinned.** Through the normal reader-backed public path, invalid executable configuration is refused before a new dispatch is accepted.

38. **Pre-fix in-memory snapshot simulation.** Inject a snapshot representing a server loaded before the fix; the new spawn seam blocks its relative executable.

39. **Restored/persisted snapshot simulation.** If snapshots or descriptors can be restored, a relative restored process image is rejected or migrated before spawn.

40. **Alternate constructor coverage.** Every internal/test/role-tool/continuation constructor that can reach spawn is exercised with a relative image and is stopped by the same seam guard.

41. **Resident-server rollout.** An operational test/handoff requires restart or fixed-reader reload of every pre-fix resident process; changing the binary/config file on disk alone is not marked remediated.

42. **Reload invalidates vulnerable snapshot.** After reload, no accepted CLI descriptor retains the pre-fix relative process image.

43. **Previously dispatched work audit.** The handoff identifies dispatches/configurations that used non-absolute executable strings before remediation as potentially having executed workspace-controlled code.

44. **Configuration inventory.** A migration check enumerates all configured executable spellings and flags bare/relative values, with no silent automatic rebinding outside the reviewed PATH.

45. **Standing-file base audit.** Prove whether the standing file is opened/read before spawn under a stable base; if it is passed as a path for child-time opening, relative values are rejected or intentionally documented as workspace-relative.

46. **Spawn file-action path audit.** Enumerate every current `posix_spawn_file_actions_*` call. Any pathname argument is absolute or replaced by a pre-opened FD.

47. **`fchdir` remains intentional.** The workspace directory FD is validated/opened through its existing contract and is the only cwd transition required for ordinary backend semantics.

48. **File-action ordering documented.** The test records the order of `fchdir`, dup/close/open actions, and spawn; no pathname-bearing action unexpectedly follows the cwd change with a relative path.

49. **Argv opacity retained.** Relative argv elements pass verbatim and are not mistaken for process-image paths.

50. **Argv cannot replace process image.** No wrapper or launch adapter interprets `argv[0]` or another descriptor string as a second executable without applying the same absolute-path invariant.

51. **Isolation enum case.** If isolation is a closed non-path setting, tests prove it contributes no pathname to spawn.

52. **Isolation path/helper case.** If isolation can name a wrapper, helper, profile, or file, each path has an explicit stable-base/absolute/FD rule and a workspace-capture regression.

53. **Environment admission audit.** User configuration cannot override the reviewed PATH, and any admitted `DYLD_*` or comparable loader-affecting variable has an explicit security decision and test.

54. **No hidden shell launch.** CLI dispatch does not pass the command through `sh -c`, `/usr/bin/env`, or another resolver that would reintroduce PATH or shell interpretation.

55. **Accepted CLI state.** `transport: cli` plus `configuration: accepted` permits exactly `launch-preflight: candidate_by_metadata` or `unavailable(reason)` and `reachability: not_applicable`.

56. **Rejected CLI state.** `transport: cli` plus `configuration: rejected(reason)` requires `launch-preflight: not_performed_due_to_configuration_rejection` and `reachability: not_applicable`.

57. **Accepted endpoint state.** `transport: endpoint` plus `configuration: accepted` requires `launch-preflight: not_applicable` and `reachability: not_checked`.

58. **Rejected endpoint state.** `transport: endpoint` plus `configuration: rejected(reason)` requires `launch-preflight: not_applicable` and `reachability: not_performed_due_to_configuration_rejection`.

59. **Rejected plus positive preflight impossible.** No rejected backend can carry `candidate_by_metadata` or `unavailable`.

60. **Accepted CLI plus skipped-due-rejection impossible.** No accepted CLI can carry `not_performed_due_to_configuration_rejection`.

61. **Endpoint plus CLI preflight impossible.** Endpoint rows cannot carry metadata-candidate or filesystem-unavailable launch evidence.

62. **CLI plus endpoint reachability impossible.** CLI rows cannot carry `not_checked` endpoint reachability.

63. **Accepted endpoint plus rejection reachability impossible.** An accepted endpoint cannot say reachability was skipped due to configuration rejection.

64. **Rejected endpoint plus `not_checked` impossible.** A rejected endpoint was not eligible for the not-contacted observation and uses the rejection-specific state.

65. **Accepted CLI absolute-path invariant in row type.** Constructing an accepted CLI row without a frozen absolute pathname is unrepresentable or refused.

66. **Removed vocabulary absent.** `runnable`, `available`, `usable`, `recommended`, and `context_dependent` do not exist in schema, examples, rendering, or generated reference.

67. **Interactive evidence remains separate.** Session/follow-up/interactive declarations remain `configured_unverified` regardless of filesystem preflight.

68. **No synthetic row verdict.** No code, colour, heading, sorting, summary, or documentation recombines accepted configuration and positive metadata into “ready” or equivalent.

69. **Unknown narrowing refused.** A backend outside accepted ∪ rejected for the current snapshot returns `unknownBackend`.

70. **Rejected narrowing returned.** Narrowing to a snapshot-rejected backend returns its rejection row rather than `unknownBackend` or an empty result.

71. **Snapshot revision visible.** Response provenance identifies the configuration snapshot used for both admission facts and frozen launch pathname.

72. **Observation provenance visible.** Launch preflight states `basis: filesystem_look`; an optional response-level `observed-at` is consistent across rows and is not framed as a dispatch guarantee.

73. **No stale-cache ambiguity.** If capability rows are cached, cache scope and revision are explicit; otherwise each call performs the promised point-in-time look.

74. **Escaping on all display strings.** Configured spelling, frozen path display, backend display, endpoint display, and rejection details pass through the shipped bounded renderer and bidi isolation.

75. **Endpoint redaction retained.** Endpoint display cannot expose userinfo, query credentials, fragments, headers, or configuration secrets.

76. **Final encoded-row ceiling.** Every state-matrix row, longest bounded rejection, longest path/endpoint display, frames, provenance, snapshot revision, and fixed vocabulary fits the proven MCP response bound.

## Confidence & Gaps
The design is buildable, not proven implemented. The reproduced defect establishes the process-image issue and justifies the cross-layer invariant. I have not seen the current spawn file-action builder, descriptor types, standing-file handling, isolation implementation, environment builder, snapshot persistence/reload path, or lifecycle point at which the seam can fail. Those sources are required before green to close tests 36 and 45–54 and to confirm whether any second workspace-capturable pathname or loader hook exists.
