# Adversarial Findings

## Summary
No-build as specified. Resolving bare executable names against the reviewed child PATH and freezing the absolute result is the right admission policy, but the single first change must be a cross-layer invariant: **the spawn seam refuses every non-absolute process-image path before applying the workspace `fchdir`**, while the configuration reader resolves or rejects earlier for usability.

## Findings

### 1. A reader-only fix leaves the security boundary bypassable
- **Severity:** Critical
- **Type:** security
- **Trigger / Repro:** Reach the spawner with a descriptor or snapshot containing `executable = "claude"` or `executable = "./claude"`—through a pre-fix in-memory snapshot, restored/persisted state, a test/internal constructor, a future alternate config path, or a regression that bypasses the reader. Set the child cwd to an attacker-controlled workspace containing an executable at that relative pathname. Call `posix_spawn`, not `posix_spawnp`.
- **Why it breaks:** Confirmed from the reproduced defect. `posix_spawn` treats a non-absolute process-image pathname relative to the child working directory after file actions. Because cowork intentionally performs `fchdir(workspace)` before execution, the workspace selects the program. Resolving at configuration load fixes the current public path into the spawner, but it does not make the launch primitive safe: any stale or alternate caller that supplies a relative executable restores arbitrary workspace-controlled code execution.
- **Suggested guard:** Enforce absolute process-image paths in two places:
  1. **Configuration admission:** expand only the supported syntax, resolve an eligible bare name against the reviewed child PATH, freeze the absolute result, and reject every other non-absolute form.
  2. **Spawn boundary:** before constructing/applying file actions, refuse any process-image path that is not absolute. This is an invariant assertion/refusal, not a second resolver.

  The spawn seam must never search PATH and must never “helpfully” absolutise against its current directory. Add a real-process test proving a planted workspace executable cannot run even when a vulnerable descriptor is injected directly below configuration.

### 2. “Resolve any relative executable” has no single honest meaning
- **Severity:** High
- **Type:** missing validation
- **Trigger / Repro:** Configure each of:
  - `claude` — a bare name;
  - `./claude`;
  - `tools/claude`;
  - `../bin/claude`;
  - `~/bin/claude`;
  - `/opt/tools/claude`.
- **Why it breaks:** The proposed sentence “resolve the executable to an absolute path at load, or refuse” leaves the base undefined for relative paths containing a slash. The reviewed PATH gives bare names a deterministic policy, but it does not define what `./tools/claude` means. Resolving it against the server cwd, config-file directory, user home, or a future workspace produces different programs. Preserving the old workspace-relative meaning preserves the exploit.
- **Suggested guard:** Freeze the grammar:
  - absolute pathname → retain as the launch pathname after supported tilde expansion and validation;
  - bare name with no slash → resolve only against the fixed reviewed child PATH, then freeze the selected absolute pathname;
  - any remaining non-absolute value containing a slash → reject by name, unless the owner separately chooses and documents one stable base such as the config file’s directory.

  `~/…` may be accepted only when expansion yields an absolute path before admission. Empty strings, `.`/`..` relative forms, and malformed tilde forms are refused.

### 3. The resolver’s search rule is still under-specified
- **Severity:** High
- **Type:** wrong result
- **Trigger / Repro:** The reviewed PATH is `/A:/B`. Test these layouts:
  - `/A/agent` absent, `/B/agent` executable;
  - `/A/agent` exists but is not executable, `/B/agent` executable;
  - `/A/agent` is a directory, `/B/agent` executable;
  - both are executable;
  - `/A/agent` is a broken symlink, `/B/agent` executable.
- **Why it breaks:** “Resolve against PATH” does not say whether the reader selects the first directory entry that exists, the first regular file, or the first metadata-admissible candidate. Those rules accept/reject different snapshots and can bind to different programs. Since dispatch no longer searches PATH, the reader’s choice becomes cowork’s permanent launch semantics rather than merely a preflight approximation.
- **Suggested guard:** Implement one reviewed resolver used only at configuration admission and specify its ordered search/error precedence. A defensible rule is: traverse the reviewed absolute directories in order; select the first candidate that satisfies the reader’s exact CLI admission policy; if none does, reject with the most specific bounded reason and evidence. Freeze both the original spelling and selected absolute pathname in the snapshot. Red-test every layout above, duplicate names, permission errors, symlink policy, and PATH directory mutation.

### 4. An absolute pathname does not identify “exactly the file” that will launch
- **Severity:** Medium
- **Type:** race
- **Trigger / Repro:** Load and inspect `/usr/local/bin/agent`, then replace the file, retarget its symlink, change a parent-directory mount, or chmod it before dispatch.
- **Why it breaks:** Resolving once ensures capabilities and dispatch refer to the same **pathname**, which closes workspace capture and repeated PATH selection. It does not freeze file identity. Pathname resolution and executable metadata can change between admission, capabilities, and spawn. Therefore the proposed wording that the capability row describes “exactly the file dispatch will launch” still overclaims.
- **Suggested guard:** State only: “the absolute process-image pathname stored in this configuration snapshot and passed to `posix_spawn`.” `candidate_by_metadata` remains a point-in-time observation of that pathname. Do not claim inode/file identity or launch assurance. A response-level snapshot revision and optional `observed-at` are useful provenance; neither closes TOCTOU.

### 5. Other child-relative path consumers require an explicit audit
- **Severity:** High
- **Type:** security
- **Trigger / Repro:** After the workspace `fchdir`, any spawn file action or launch wrapper interprets another relative pathname—for example a relative path supplied to an `addopen` action, an isolation wrapper/profile, a standing-instructions file passed for the child to open, or another executable used as a helper. Plant the corresponding file in the workspace.
- **Why it breaks:** Strong hypothesis; source for these fields was not supplied. The executable was captured because the kernel interpreted its relative pathname after the child cwd changed. POSIX applies the same tracked-working-directory rule to relative pathnames used by spawn file actions. The same class can therefore exist anywhere cowork or the spawn machinery interprets a descriptor value as a pathname after `fchdir`.
- **Suggested guard:** Audit by **interpreter**, not by field name:
  - process image and any wrapper/helper executable → absolute, reader-admitted, spawn-asserted;
  - paths used by spawn file actions → absolute or opened to a file descriptor in the parent before the cwd action;
  - standing file read by cowork → resolve/open under an explicit stable base before spawn, preferably pass content or an FD;
  - workspace → intentionally caller-selected, resolve/open as the workspace FD under its existing security contract;
  - ordinary `argv` strings → remain opaque; the kernel does not resolve them, and the backend may intentionally interpret relative paths against the workspace;
  - isolation settings → inspect whether they name a process image, profile path, file-action path, or merely an enum, then apply the corresponding rule.

  Do not blindly absolutise every argv element; that would rewrite backend semantics.

### 6. Already-running servers remain exploitable until their vulnerable snapshots die
- **Severity:** Critical
- **Type:** security
- **Trigger / Repro:** A resident cowork process loaded a bare or relative executable before the fixed binary/configuration reader is deployed. The executable remains in its in-memory snapshot. Updating files on disk without terminating or reloading that process does not alter the snapshot. Dispatch into a workspace containing the matching relative executable.
- **Why it breaks:** Confirmed blast-radius consequence. This is a live resident-server vulnerability, not only a bad configuration accepted by future loads. A reader fix affects newly created snapshots only. Any dispatch already launched through the vulnerable path may also have executed workspace-controlled code with cowork’s worker environment and user permissions.
- **Suggested guard:** Treat rollout as a security migration:
  - require all resident cowork processes to restart or atomically reload through the fixed reader;
  - make the new spawn-boundary absolute-path refusal protect any old/restored snapshot that reaches the new code;
  - reject or migrate persisted snapshots if they exist;
  - on startup, refuse every accepted CLI descriptor whose frozen launch path is not absolute;
  - emit a clear snapshot-relative rejection requiring reload after install/config correction;
  - audit configurations containing non-absolute executables and records/workspaces where those names existed at dispatch time.

  Do not claim remediation merely because the configuration file or binary on disk was changed.

### 7. The capabilities state matrix must make impossible combinations unrepresentable
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** Construct or render a row such as:
  - configuration rejected + `candidate_by_metadata`;
  - accepted CLI + `not_performed_due_to_configuration_rejection`;
  - endpoint + CLI metadata preflight;
  - accepted endpoint + reachability “not performed due to rejection”;
  - rejected endpoint + reachability `not_checked`;
  - accepted CLI carrying a relative launch pathname.
- **Why it breaks:** The two evidence layers prevent a synthetic verdict only if transport, configuration admission, preflight, and reachability form a closed product type. Independent optional enums permit semantically impossible combinations and leave callers to infer whether omission means success, not applicable, or not performed.
- **Suggested guard:** Encode and red-test this exhaustive matrix:

  | Transport | Configuration | Launch preflight | Reachability |
  |---|---|---|---|
  | CLI | accepted | `candidate_by_metadata` **or** `unavailable(reason)` | `not_applicable` |
  | CLI | rejected(reason) | `not_performed_due_to_configuration_rejection` | `not_applicable` |
  | endpoint | accepted | `not_applicable` | `not_checked` |
  | endpoint | rejected(reason) | `not_applicable` | `not_performed_due_to_configuration_rejection` |

  Additional invariants:
  - every accepted CLI snapshot carries an absolute frozen process-image pathname;
  - no accepted snapshot contains an unresolved bare name or relative path;
  - `context_dependent`, `runnable`, `available`, `usable`, and `recommended` do not exist;
  - descriptor session/follow-up evidence remains independently `configured_unverified`;
  - a rejected row reports the reader’s snapshot reason verbatim and capabilities never recomputes admission;
  - narrowing to a name outside accepted ∪ rejected returns `unknownBackend`.

## Survived
- **Load-time resolution is preferable to absolute-only configuration** for bare names, provided it resolves only against the fixed reviewed child PATH, freezes the absolute result, and is backed by the spawn-boundary absolute invariant. It preserves safe convenience without consulting the operator shell’s PATH.
- A bare name resolvable only through the operator’s shell or Homebrew path outside the reviewed child PATH is correctly rejected for the current snapshot. It may become accepted only after the policy/environment changes and configuration is reloaded.
- Refusing all non-absolute values would also be secure, but it is not necessary once the bare-name grammar and resolver are exact. Relative values containing a slash should still be refused unless a stable base is explicitly chosen.
- There was no context-independent truthful `candidate_by_metadata` row for the old relative executable. Without a workspace argument, the pathname and metadata were workspace-dependent; resolving/displaying it under another cwd would describe the wrong candidate.
- `candidate_by_metadata` about the frozen absolute pathname is truthful as limited evidence, not as a launch verdict.
- A response-level observation time is optional. Snapshot revision, stored absolute pathname, preflight basis, and point-in-time wording carry the load-bearing provenance.
- Unknown narrowing remains a refusal because the current accepted/rejected configuration snapshot is a closed vocabulary.
- Endpoint `reachability: not_checked`, CLI metadata provenance, and `configured_unverified` interactive claims remain separate facts.

## Confidence & Gaps
The user supplied a reproduced `posix_spawn` exploit and verified that the spawner uses `posix_spawn`, applies the workspace with an `fchdir` file action, accepts arbitrary executable strings today, and does not perform PATH search. POSIX.1-2024 supports the key mechanism: a non-absolute `posix_spawn` process-image pathname is interpreted relative to the child working directory after file actions. I could not inspect the actual configuration descriptor, snapshot type, spawn seam, order of file actions, standing-file handling, isolation implementation, persistence/reload lifecycle, path validator, or whether any helper/wrapper executable exists. Those files are required to close finding 5, prove the spawn-boundary guard’s placement, and enumerate the exact operational blast radius.
