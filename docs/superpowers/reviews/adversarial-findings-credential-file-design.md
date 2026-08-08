# Adversarial Findings

## Summary
Not robust enough to build as written. The most dangerous break is that the credential-file trust policy is neither integrity-complete nor authoritative at the moment of use: the stated mode rule can permit non-owner writes, and a file that was safe or absent at startup can be replaced before resolution and then read without re-establishing trust.

## Findings

### 1. The permission rule protects secrecy but can permit credential tampering
- **Severity:** High
- **Type:** security
- **Trigger / Repro:** Create `.env` owned by the cowork user with mode `0620` (`u=rw,g=w`) where another local account is in the file's group. The stated refusal condition is only "group or other read → REFUSE", so this mode has no forbidden read bit. The other account overwrites `NVIDIA_API_KEY=...` with a different valid credential. Cowork later resolves and uses the attacker-written value.
- **Why it breaks:** The normative rule in `2026-08-08-credential-file-design.md:83-84` establishes confidentiality against group/other reads, but not integrity against group/other writes. The same-UID attacker is explicitly out of scope, but a different local UID is not (`TARGET.md:3`). A different valid credential can select a different billing/account boundary, exactly the class of harm called out in `TARGET.md:21`. The later prose calls this "A 600 file" (`2026-08-08-credential-file-design.md:98-100`), but that is stricter than the actual refusal rule; the design therefore does not specify which policy is authoritative. Extended ACLs and ownership are also unspecified, so "owner only" is not established by the text supplied.
- **Suggested guard:** Define trust as an exact predicate, not a prose mode example: current effective UID owns the object; owner read is present; no group/other permission bits grant access or mutation; the ACL policy is explicit and conservative; and the object is a regular file. Verify that predicate on the same opened file descriptor that will be read. Add tests for `0620`, `0602`, wrong owner, and any supported ACL cases.

### 2. Startup trust is stale before the credential is used
- **Severity:** High
- **Type:** security
- **Trigger / Repro:** Start cowork with no `.env`, or with a safe mode-`0600` `.env`. After startup but before the first credential resolution, create/atomically replace it with a mode-`0644` file, or `chmod 0644` the existing file. Dispatch a backend whose credential falls through to the file.
- **Why it breaks:** The design explicitly checks permissions only at startup and reads the value later (`2026-08-08-credential-file-design.md:44-53`). Nothing re-establishes that the object read at resolution is the object whose permissions were checked. The "file absent at startup, appears later" case is even stronger: no permission check has ever run on the object that is read. This falsifies the guarantee that an operator learns an unsafe file at startup before it can be used (`2026-08-08-credential-file-design.md:55-57`). A path-level `stat` immediately before a separate path-level read would still be racy.
- **Suggested guard:** Treat startup validation as preflight only. At every file-backed resolution, open the candidate once, then verify ownership/type/permissions on that exact descriptor with `fstat`, and read from that descriptor. If symlinks are not intentionally supported, reject them at open. Never let a startup observation authorize a later pathname read.

### 3. `Credentials.value(of:) -> String?` cannot report file-source failure truthfully
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** Let the file pass startup, then make it unreadable before resolution (`chmod 000`), replace it with a directory/special file, introduce invalid encoding or malformed syntax, or cause an ordinary read error. Call `value(of:)`.
- **Why it breaks:** The existing seam is `func value(of:) -> String?` (`2026-08-08-credential-file-design.md:21-24`). An environment dictionary lookup naturally has "value or absent"; a dynamic file source adds at least "absent", "unreadable", "unsafe", and "malformed". The return type cannot distinguish them. An implementation must therefore collapse a source fault to `nil`, escape through an untyped side channel/process termination, or violate the protocol. Collapsing it to `nil` causes cowork to state or act on "credential absent" when it has only established "credential could not be resolved", violating the governing truthfulness rule in `TARGET.md:15`. This is distinct from the already-known absence-vs-provider-rejection gap; the file introduces a third class of observation before any provider request. It also disproves the claim that this is necessarily "one new implementation, not a refactor" (`2026-08-08-credential-file-design.md:21-24`).
- **Suggested guard:** Change the seam to carry typed failure, for example a throwing lookup or `Result<String?, CredentialResolutionError>`, with distinct cases for absent, unreadable, unsafe metadata, malformed file, oversized input, and other I/O failure. The caller must fail before child launch/request disclosure on any unresolved source fault without relabeling it as absence.

### 4. "Launch environment wins" can silently use the wrong valid account
- **Severity:** High
- **Type:** wrong result
- **Trigger / Repro:** Put the intended organization credential `A` in `.env`. Start cowork from a shell/launcher that already contains a stale but still-valid credential `B` under the same name. Resolve the credential and make a request.
- **Why it breaks:** The design silently chooses `B` (`2026-08-08-credential-file-design.md:68-71`). If `B` is valid, there is no rejection to expose the mistake: requests can be billed to or authorized as the wrong account. The justification that an exported value is "a deliberate act for one run" is not established; cowork can observe that the variable exists, but it cannot establish whether it was deliberately exported for this cowork invocation, inherited from a long-lived shell, launch wrapper, IDE, or other parent. This preserves the most dangerous "launcher determines credential" case from the problem statement: wrong-but-present rather than missing.
- **Suggested guard:** Do not silently choose between two different credential values. If both sources contain the name and their non-empty values differ, fail resolution as an explicit source conflict; if they are byte-identical, proceed. If one-run overrides are required, make the override an explicit cowork mechanism/source choice rather than inferring intent from inherited process state. Define empty-string semantics at the same time.

### 5. An unrelated optional `.env` can take the entire server down
- **Severity:** Medium
- **Type:** other
- **Trigger / Repro:** Configure cowork with no `env:` credential references at all. Leave a stale `.env` beside the configuration with mode `0644`. Start cowork.
- **Why it breaks:** The design says any unsafe file refuses service before any tool is served (`2026-08-08-credential-file-design.md:48-49,83-84`), even though the same document says the file is "not configuration" (`2026-08-08-credential-file-design.md:90-100`) and that no file is an ordinary case (`2026-08-08-credential-file-design.md:86-87`). In this repro, cowork would never read a byte from the file and no configured backend depends on it, yet every backend is unavailable. The cited records-root precedent does not establish proportionality: the supplied context says unreadable configuration is globally fatal (`TARGET.md:14`), while this file is expressly not configuration.
- **Suggested guard:** Scope validation to actual use. At minimum, do not inspect/refuse over `.env` when the immutable configuration contains no credential reference that can resolve from it. A cleaner rule is authoritative validation at resolution and a precise failure for the affected dispatch. If early fail-fast is retained, preflight only credential names that can actually fall through to the file.

### 6. The `.env` format is not specified tightly enough for two correct implementations to agree
- **Severity:** Medium
- **Type:** wrong result
- **Trigger / Repro:** Use any of these lines and implement the prose literally in two different reasonable ways: `TOKEN=a=b`; `TOKEN="abc#def"`; ` TOKEN = abc `; `TOKEN=#abc`; duplicate `TOKEN=one` / `TOKEN=two`; CRLF line endings; `1TOKEN=x`; `TOKEN=`; a UTF-8 BOM on the first line; or an invalid/malformed line unrelated to the requested name.
- **Why it breaks:** The entire grammar is currently "NAME=value", comments/blank lines, and an optional leading `export ` (`2026-08-08-credential-file-design.md:79-81`). It does not define delimiter choice, quoting/escaping, inline comments, whitespace trimming, duplicate precedence, CRLF handling, encoding/BOM behavior, empty values, valid names, malformed-line policy, or whether one malformed unused line invalidates the file. Those choices change the credential bytes sent on the wire. The universal compatibility claim that this "matches every other env-file tool" (`2026-08-08-credential-file-design.md:68-71`) is therefore not established even internally: there is not yet a concrete syntax to compare.
- **Suggested guard:** Specify one canonical grammar and test corpus before implementation. At minimum define: encoding; accepted line endings; exact full-line comment syntax; exact `export ` syntax; one shared credential-name validator; split on the first `=`; whether the value is raw or quoted/escaped; whether whitespace is data or syntax; duplicate names as an error rather than hidden precedence; empty-value semantics; NUL rejection; malformed-line behavior; and terminal-newline behavior. Parser errors for a secrets file must report line number/structure without echoing raw value bytes.

### 7. A mode-safe pathname is not necessarily a bounded regular file
- **Severity:** Medium
- **Type:** resource exhaustion
- **Trigger / Repro:** Put a FIFO at the `.env` path with mode `0600` and perform a credential resolution; a blocking file read can wait indefinitely. Separately, put a very large regular file at the path with safe mode and resolve one name; an unbounded read/parse can consume arbitrary memory and CPU.
- **Why it breaks:** The trust rule specifies location, shape, mode, and absence, but no filesystem object type or size bound (`2026-08-08-credential-file-design.md:73-88`). A FIFO or enormous regular file can satisfy the stated permission condition. Because this is on the synchronous credential path immediately before launch/request, a blocked or unbounded read stalls the operation at the worst possible point.
- **Suggested guard:** Define and enforce a regular-file-only policy and explicit maximum file/line sizes. Open in a manner that cannot hang on a special file merely to discover its type, verify type and size on the opened descriptor, and perform a bounded read. Explicitly define symlink handling rather than inheriting platform pathname behavior accidentally.

### 8. Per-name lookup can mix credential-file generations inside one child environment
- **Severity:** Medium
- **Type:** race
- **Trigger / Repro:** This applies if one CLI dispatch can resolve more than one credential name through `Credentials`. Version A contains `KEY1=A1` and `KEY2=A2`. Resolve `KEY1`, atomically rotate `.env` to version B containing `KEY1=B1` and `KEY2=B2`, then resolve `KEY2` while constructing the same child environment. The child receives `A1` + `B2`, a credential set that never existed in any file generation.
- **Why it breaks:** The only shown seam is a single-name `value(of:)` call (`2026-08-08-credential-file-design.md:21-24`), while the supplied context says CLI credentials are resolved while constructing a dispatch's child environment (`TARGET.md:10-11`). Reading at the last responsible moment does not itself define a consistency boundary. **This is a strong hypothesis, not a confirmed break**, because the supplied evidence does not show whether one dispatch can declare multiple credential names or whether the caller already snapshots/caches resolution.
- **Suggested guard:** If multiple names can be resolved for one launch, define the launch-environment construction as one credential-resolution transaction: open/validate/read one file generation, resolve every required name against that snapshot plus the fixed launch-environment snapshot, then discard it. Add a rotation-between-lookups test. If the schema proves one credential maximum, document that invariant and this finding disappears.

### 9. Malformed-file diagnostics can bypass "known credential bytes" redaction
- **Severity:** Medium
- **Type:** security
- **Trigger / Repro:** Put a secret on a malformed line, for example `NVIDIA_API_KEY sk-live-secret-without-equals`, then trigger resolution. If the parser error includes the raw line/value, persist or emit that diagnostic through a cowork-owned boundary.
- **Why it breaks:** ADR 006 clause 7, supplied in `TARGET.md:12`, redacts **known credential bytes**. A malformed line may fail before the bytes are recognized/registered as a credential. The design does not specify a safe diagnostic contract for parse failures. **This is a strong hypothesis, not a confirmed leak** because no parser/error-rendering/redactor integration code was supplied.
- **Suggested guard:** Secret-file parser diagnostics must never include raw line text or candidate value bytes; use path, line number, and structural error only, with a safely validated name at most. For successful resolution, register the resolved bytes with any dispatch-scoped redaction mechanism before an operation that can emit child/request/output diagnostics. Tests should use a canary secret in malformed input and assert it never appears in persisted or returned errors.

### 10. "Cowork never holds a secret it is not about to use" is not earned by this design
- **Severity:** Low
- **Type:** other
- **Trigger / Repro:** Put `KEY_A=...` and `KEY_B=...` in `.env`, then resolve only `KEY_A`. Implement the straightforward file lookup by reading the whole file into `Data`/`String` and parsing it.
- **Why it breaks:** The design concludes that cowork "therefore never holds a secret it is not about to use" (`2026-08-08-credential-file-design.md:55-57`). Startup-vs-resolution timing only establishes when the file is read; it says nothing about how narrowly it is read. A whole-file buffer necessarily holds `KEY_B` while resolving `KEY_A`, even if only transiently. The claim is stronger than the mechanism supplied.
- **Suggested guard:** Either narrow the claim to what is actually required—e.g. cowork does not retain file credential values for process lifetime and only retains a dispatch's resolved values as long as required—or specify a bounded streaming lookup that does not retain unrelated values. Do not make the stronger memory-exposure claim unless tests/implementation establish it.

### 11. "A dispatched CLI agent's environment is unchanged by it" is literally false
- **Severity:** Low
- **Type:** other
- **Trigger / Repro:** Launch cowork without `KEY` in its process environment, put `KEY=value` in `.env`, and dispatch a CLI row that declares the `env:KEY` credential.
- **Why it breaks:** Before this feature, that child could not receive `value`; after this feature, it can. The design says "A dispatched CLI agent's environment is unchanged by it" and then immediately explains the condition under which the file's value reaches a declared worker (`2026-08-08-credential-file-design.md:61-66`). What remains unchanged is the **allow-list/routing rule**, not the concrete child environment. This wording can hide the exact behavioral delta that needs regression tests.
- **Suggested guard:** Replace the claim with: "The worker-environment construction policy is unchanged: only a credential name already declared by that worker may be inserted. The value for that declared name may now resolve from the adjacent file." Test both declared and undeclared names.

## Survived
- The decision to derive `.env` from the already-computed configuration path rather than hard-code `~/.cowork/.env` is coherent with custom configuration paths and avoids making tests implicitly read the real user's default secret file (`2026-08-08-credential-file-design.md:26-31`).
- Reading credential **values** at the last responsible moment is the right lifetime boundary in principle (`TARGET.md:10`; `2026-08-08-credential-file-design.md:33-36`). The failure is using a startup trust observation as authority for that later read, not the late read itself.
- The scope rule that the file does not become a wholesale worker environment survives the attack given ADR 006 clause 5: a child only receives names its row already declares (`TARGET.md:11`; `2026-08-08-credential-file-design.md:61-66,96-97`).
- The design does not claim to fix the already-known absence-vs-provider-rejection gap; it explicitly leaves that slice open (`TARGET.md:13`; `2026-08-08-credential-file-design.md:101-104`). I did not count that acknowledged gap as a new finding.
- Keeping literal credential values out of TOML remains internally consistent with ADR 006 clause 1 (`TARGET.md:9`; `2026-08-08-credential-file-design.md:113`).
- The claim that changing credential values cannot add/remove configured backend definitions is coherent with the supplied architecture: the configuration is read once before tools are served, while this file supplies values only (`TARGET.md:14`; `2026-08-08-credential-file-design.md:93-95`).

## Confidence & Gaps
The design-level findings above are high confidence where marked confirmed, but no implementation/diff was supplied beyond the design and context. To confirm or eliminate the two marked hypotheses and probe further, I would need the `Credentials` protocol implementations and composition root, the code that constructs one CLI child environment, the endpoint first-request/fixed-per-dispatch credential path, the redaction registration/output-boundary code, and the proposed filesystem/parser implementation. Those would determine whether lookups are already transaction-scoped, whether parse/I/O errors currently have an out-of-band typed path, whether symlinks/ACLs/object type are already constrained elsewhere, and whether malformed input can reach diagnostics.

Under the requested isolated mode, there is also no supplied evidence supporting the universal claim that the precedence behavior "matches every other env-file tool"; I therefore treat that as unearned rather than attempting to verify it externally. The evidence likewise does not specify canonicalization of `configurationPath`, ownership/ACL policy, or whether a CLI row can declare multiple credentials; those are the main remaining attack surfaces.
