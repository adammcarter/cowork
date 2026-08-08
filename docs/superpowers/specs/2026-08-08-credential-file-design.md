# A credential file cowork reads itself

**The problem, in one line:** a `credential = "env:NVIDIA_API_KEY"` pointer
resolves only from the environment cowork happened to be launched with, so
whether a key works depends on who started the server rather than on anything
cowork can see.

Observed on this machine today. The key was in `~/.cowork/.env` beside the
config, mode 600, and cowork could not see it — a shell line had to export it
first. Start the same cowork from launchd, from a different shell, or on a host
whose profile nobody edited, and the credential is silently absent.

**And the diagnosis it produces is cowork's own, which is worse than it sounds.**
`Provider.resolvedCredential` throws `Unusable.credentialMissing` the moment a
lookup returns nil. So a key that is present on disk and merely unreachable is
reported by cowork, in cowork's words, as *missing*. Round two corrected the
first draft here: the failure never had to reach a provider to be wrong.

**v3, after two adversarial rounds.** Round one: eleven findings, four High —
nine adopted, one declined by the user with the reason recorded, one dissolved
against the code. Round two: eleven more, two High — **all eleven adopted**,
and one of them was confirmed by measurement rather than argument. The two
rounds moved the design four times; each move is named where it happened.

## The four things review moved

```
  1  THE LOOKUP COULD NOT TELL THE TRUTH               round 1, finding 3
     value(of:) -> String? has one word for "not set" and none for
     "unreadable". With `credentialMissing` already thrown on nil, an
     unreadable file would have made cowork STATE the credential was
     missing. It throws typed failure now.

  2  A PATHNAME CHECKED IS NOT THE OBJECT READ         round 1, finding 2
     Startup is preflight and grants nothing. The predicate is verified
     with fstat on the very descriptor the bytes come from.

  3  AND THE FINAL DESCRIPTOR IS NOT ENOUGH EITHER     round 2, finding 1
     O_NOFOLLOW guards only the LAST component. An intermediate directory
     swapped for a symlink redirects cowork to a different, perfectly
     valid, owner-600 `.env`. The directory is pinned now, and both the
     configuration and the credential file are opened through it.

  4  MODE CANNOT PROVE HISTORY                         round 2, finding 2
     Raised as a hypothesis, CONFIRMED here by measurement (below). A
     writable descriptor opened before `chmod 0600` goes on writing after
     it, and fstat on cowork's own descriptor reports 0600 throughout.
```

### Finding 4 was measured, not argued

Round two could not confirm it without platform evidence. Fifteen lines of
throwaway C, run on this machine, discarded after:

```
  open(path, O_RDWR, 0666)  → write "KEY=ORIGINAL"
  chmod(path, 0600)             the file is "fixed" in place
  fstat(that same fd)       → mode 0600                    ← cowork's own view
  write(that same fd)       → SUCCEEDED, 12 bytes
  read the file             → KEY=REPLACED
```

**Confirmed.** Metadata describes the present and says nothing about who already
holds a handle. The design therefore claims nothing about historical integrity,
and says what an operator must actually do instead.

## The trust boundary

**One pinned directory, and everything through it.** The configuration
directory is opened and validated once at start-up; the configuration is read
through that descriptor and `.env` is later opened with `openat` relative to the
same one. This is the repo's existing idiom — `Standing.swift` already holds a
directory descriptor and does `openat(directory, filename, …)` through it.

```
  THE DIRECTORY, at start-up, once
    effective UID owns it                 not "the user" — the account cowork
                                          runs as
    it is a directory                     established on the descriptor
    no group or other bit at all          write, and therefore rename and
                                          delete, is what matters here
    no ACL granting another party         a mode check alone is defeated by one
    acquired without following a link

  THE FILE, at EVERY resolution, through that directory descriptor
    openat(dir, ".env", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    a REGULAR file                        a FIFO at 0600 passes a mode test and
                                          blocks the credential path for ever
    owner read REQUIRED                   see below — this is not "0600 exactly"
    owner execute FORBIDDEN
    no group or other bit at all
    no ACL granting another party
    within the ceiling, ENFORCED BY THE READER

  and the bytes come from THAT descriptor. Replacing or unlinking the
  pathname afterwards changes nothing: the descriptor still names the object
  that was checked, and the race has no window.
```

**Owner bits, stated separately** — round two, finding 10 caught the first draft
saying both "no group or other bits" and "`0600` exactly", which are different
rules. For a read-only consumer: **owner read required, owner write optional,
owner execute forbidden, every group and other bit forbidden.** `0400` and
`0600` are trusted; `0700` is not.

**What the predicate does NOT establish** — round two, finding 2, measured
above. It can establish that a *new* hostile open would fail. It cannot
establish that no writable handle opened earlier still exists.

```
  ⚠ RECOVERING AN EXPOSED FILE MEANS REPLACING THE INODE, NOT CHMOD.
    Write a fresh file at restrictive permissions in the trusted directory
    and rename it into place. `chmod 0600` on a file another party has had
    open leaves that party writing to it, and cowork cannot see that.
```

**Preflight runs only when the file could actually answer.** Round one, finding
5 and round two, finding 8. Preflight exists so an operator learns at start-up
rather than hours in, and it grants nothing. It runs **iff at least one loaded
`env:NAME` reference returns absent from the launch-environment source, under
the same empty-value rule used at resolution.** Not "the configuration mentions
`env:`" — under this design's precedence, a name the environment already
supplies can never reach the file, and refusing service over it would be the
foot-gun round one found wearing a smaller hat.

## The five outcomes, one vocabulary

Round two, finding 5: the first draft said `unsafe` in one document and
`untrusted` in the other, and an oversized-but-valid file had no home at all.
Five outcomes, and the vocabulary is the same everywhere:

```
  absent        from the PINNED directory, no `.env` entry — or a fully parsed
                file with no non-empty value under the requested name
  unavailable   cowork could not open, could not query metadata, or could not
                read. An observation about the RESOLVER, not about the file:
                trust was never established either way
  untrusted     the object is POSITIVELY established to violate the predicate.
                A directory lands here. A final symlink O_NOFOLLOW refused
                lands here. Wrong owner, wrong bits, hostile ACL land here
  oversized     more than the ceiling, decided by the reader
  malformed     bytes within the bound that violate the grammar
```

The distinction that earns its place is `unavailable` versus `untrusted`. "I
could not read it" and "it is not to be trusted" are different claims, and only
one of them is about the file.

## The numbers, and who owns them

```
  the file       65_536 raw bytes INCLUSIVE — accept exactly 65_536, refuse
                 65_537. `Standing.ceilingBytes` already, so it is one number
                 to remember rather than two. BOM, CR and newline bytes count,
                 because they are what consumes the I/O

  ENFORCED BY THE READER, not by fstat — round two, finding 4. Read at most
  ceiling + 1 bytes and fail the moment byte 65_537 exists. An fstat size is
  an early refusal; it is not a bound, because the inode can grow after it

  the name       owned by `CredentialReference`, NOT by this parser, and 256
                 ASCII characters inclusive. A file-parser-only limit lets
                 configuration accept an `env:NAME` the file could never
                 legally define — an unreachable reference by construction

  no separate line ceiling. The file cap covers it.
```

## The grammar, as an ordered pipeline

Round two, finding 7: the first draft listed transforms without an order, and
they do not commute — trim-then-unquote and unquote-then-trim disagree about
`TOKEN = " abc " `. So the parser is specified as steps, in this order:

```
   1  enforce the raw byte cap                    reader-bounded, ceiling + 1
   2  refuse any NUL byte
   3  validate UTF-8
   4  strip a BOM, at byte offset 0 only
   5  split on LF; strip at most one terminal CR per line
   6  a line whose first non-layout byte is `#` is a comment; a line of only
      layout is blank. LAYOUT IS ASCII SPACE AND TAB, nothing else — a
      Unicode-aware trim would eat credential bytes
   7  after optional leading layout, `export` followed by at least one
      space or tab is stripped
   8  split on the FIRST `=`
   9  trim layout around the name, and around the still-quoted value
  10  validate the name against the shared validator
  11  if the value's first and last byte are the same supported quote, strip
      exactly that one pair — and do NOT trim the interior again
  12  an empty value after all of this is ABSENT, matching what
      `EnvironmentCredentials` already does with an empty variable
```

**There is no inline-comment syntax.** Round two, finding 6 caught the first
draft claiming both that every `#` after the `=` is value and that a comment
after a value is refused — which cannot both hold, because the parser has no
fact by which to tell them apart. One rule: **every byte after the first `=`,
after the steps above, is value.** `TOKEN=secret # rotate-me` is a secret with
` # rotate-me` on the end of it, and there is no rule that quietly removes it.

```
  REFUSED as malformed
    a duplicate name          two answers to one question. The TOML reader
                              already refuses a duplicate key
    an invalid name           [A-Za-z_][A-Za-z0-9_]*, ≤ 256
    a line with no `=`        neither comment, blank, nor assignment: a typo
    a NUL byte, bad UTF-8

  NOT SUPPORTED, and refused rather than half-honoured
    ${OTHER} interpolation · multi-line values
```

**A diagnostic never quotes the file.** Round one, finding 9: a secret on a
malformed line is not yet known to be a credential, so ADR 006 clause 7's
redaction of *known* bytes cannot protect it. Path, line NUMBER, structural
fault. Never the line, never a candidate value, a name only after it validates.

## The seam

```
  before   func value(of: CredentialReference) -> String?
  after    func value(of: CredentialReference) throws(CredentialFault) -> String?

           absent → nil.  unavailable · untrusted · oversized · malformed →
           throw, and the dispatch fails BEFORE launch or request disclosure,
           saying which.
```

This is round one's sharpest finding and the spike's own error: the spike
concluded "one new implementation, not a refactor" and it was wrong. The seam
changes, and so does every caller.

## What the user decided at framing

**Cowork only.** The file resolves `credential = "env:NAME"` pointers and
nothing else. The worker-environment construction policy is unchanged (ADR 006
clause 5): a value reaches a child only under a name that child's own row
already declares. What is new — round one, finding 11 — is that the value for
such a declared name may now come from the file.

**The launch environment wins, silently.**

> **Round one, finding 4, DECLINED — with the reason, because a declined
> finding that later comes true and was never written down is the expensive
> kind.** A stale exported key that is still *valid* bills the wrong account and
> produces no error anywhere. The alternatives — refuse on disagreement, or
> record which source answered — were put to the user with that argument, and
> the user chose the silent override for per-run overriding and familiar
> behaviour. **Accepted on purpose, not overlooked.**

**And the claim around it is narrowed, because round two was right that it was
false.** This does not make a credential launcher-independent; clause 2 makes
the *effective* credential launcher-dependent by policy. What it provides is a
**launcher-independent fallback when the process environment supplies nothing.**
The justification "an explicit export is the more specific instruction" is
dropped too: cowork cannot establish that an inherited variable was exported
deliberately for this run, and relabelling inherited state as intent is exactly
the kind of unearned adjective this repo removes.

## Dissolved against the code, with the evidence

Round one, finding 8 — resolving two names for one dispatch could mix two
generations of the file. Correctly flagged as a hypothesis, and it does not hold
here:

```
  Provider.swift:37     public let credential: CredentialReference?
                        AT MOST ONE, and only a provider has one at all
  Descriptor.swift      a CLI row carries NO credential reference today
  Dispatcher.swift:961  resolved once, for that dispatch
```

**It becomes live the moment a CLI row gains a credential or a provider gains a
second**, and resolution must then be one transaction over one generation of the
file. Written down so the next person meets it before the bug does.

## What it is not

```
  not configuration     read for values, not decisions. A change to it cannot
                        alter which backends exist
  not a worker env      ADR 006 clause 5 stands
  not a secret store    no encryption, no keychain, no rotation
  not integrity proof   see the measurement. Mode describes now, not history
  not a fix for absence being told apart from rejection
                        ADR 006 clause 9 stays open. This slice makes the value
                        FINDABLE and stops a source fault being called absence
  not a memory guarantee
                        no file value is retained for the process lifetime, and
                        a resolved value lives as long as its dispatch needs it.
                        Round one, finding 10: parsing a file holds what it
                        parses, and the stronger claim was withdrawn
```

## Why not the alternatives

| | Why it loses |
|---|---|
| Keep the shell line | It is what broke. The shell that starts an MCP server is not one anybody edits deliberately |
| Read the OS keychain | A prompt, a GUI, and an entitlement — in a stdio server with no user. Right eventually, wrong for a file that already exists at mode 600 |
| Put values in the TOML | ADR 006 clause 1 refuses it: a config file is copied, diffed and pasted into issues |
