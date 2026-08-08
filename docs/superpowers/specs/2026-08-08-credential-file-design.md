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

**v6, after five adversarial rounds — and the fifth returned no structural
change.**

```
  round 1   11 findings, 4 High   9 adopted · 1 declined by the user, with the
                                  reason recorded · 1 dissolved against the code
  round 2   11 findings, 2 High   all adopted; one confirmed by MEASUREMENT
  round 3   12 findings, 4 High   all adopted; the fix made the design SMALLER
  round 4    7 findings, 2 High   all adopted; my "unreachable" was not
  round 5    3 findings, 0 High   BUILDABLE after them, and no redesign left
```

Five moved the design structurally; each is named where it happened. Round five
also answered a question I put to it — whether to drop custom configuration
paths and support only the default location — with no: a robust default still
needs secure namespace acquisition, so the walk is not credential-specific
complexity that scoping could remove.

**And its one recommendation was overturned by measurement.** Round five
proposed refusing *any* extended ACL as the exact, testable rule, and asked me
to verify the default install first. Measured on this machine:

```
  /                        no extended ACL
  /Users                   no extended ACL
  /Users/<me>              0: group:everyone deny delete       ← ONE entry
  /Users/<me>/.cowork      no extended ACL
```

A macOS home directory carries a DENY entry by default. "Refuse any extended
ACL" would refuse the default installation over an entry that makes it *safer*.
So the rule is narrower and exact: **refuse an entry that GRANTS a right to
another party; a deny-only entry is permitted, because it removes authority
rather than conferring it.**

## The five things review moved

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

  5  AND NEITHER IS ENOUGH: THE WALK ITSELF               round 4, finding 1
     I claimed the source contract made path redirection unreachable. It
     did not. O_NOFOLLOW answers "is this a symlink", not "could somebody
     choose which real directory this name means before I open it" — two
     ordinary directories renamed under a mutable ancestor redirect the
     whole walk with no symlink anywhere. Mutation safety is checked at
     EVERY ancestor now, and ancestors need mutation safety rather than
     ownership: a root-owned prefix is fine, because no in-scope attacker
     can rename its entries.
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

### First, the configuration source contract — because it dissolves four attacks

Round three spent four of its findings on attacks that all begin the same way:
a configuration path whose *earlier components* another account can redirect.
Round three's own suggestion is the right one, and it is cheaper than defending
each attack separately — **say what a configuration source is, and refuse the
rest by name.**

```
  A CONFIGURATION SOURCE IS
    an ABSOLUTE path, walked from a descriptor for `/`. No `..`, no empty or
      `.` components — refused rather than given backtracking semantics
    walked COMPONENT BY COMPONENT, and at each step, BEFORE resolving the next
      name, the current directory is established as not mutable by any
      unprivileged principal in ADR 002's threat model. Ancestors do NOT need
      to be owned by the effective UID: a root-owned `/` or `/Users` is fine
      precisely because no in-scope attacker can rename entries in it
    a SYMLINK COMPONENT IS FOLLOWED when neither the link nor the directory
      holding it is mutable by an in-scope attacker, and refused otherwise.
      The walk continues from the target under the same rules
    ending in a directory the effective UID owns and no other party can mutate
    holding a REGULAR FILE, not a symlink, not a stream
    that file having its OWN integrity predicate — see below
    and NOT the same inode as the credential file — see below

  ANYTHING ELSE IS REFUSED BY NAME, BEFORE THE FILE IS PARSED
    `/dev/stdin` and friends       have no sibling directory to hold a
                                   credential file. Refused rather than given
                                   an invented credential root
    a symlinked config             would put the configuration outside the
                                   directory whose trust justifies the boundary
    a relative path                has no anchor this design can name, and two
                                   implementations would pick different ones
    an ancestor another account    round four, finding 1: `O_NOFOLLOW` answers
      can rename entries in        "is this a symlink", NOT "could somebody
                                   choose which real directory this name means
                                   before I open it". A rename of two ordinary
                                   directories redirects the whole walk, with
                                   no symlink anywhere. Refused even when the
                                   FINAL directory is private
    a symlink an in-scope          the link itself is the redirection, so the
      attacker could retarget      link gets the mutation predicate too
```

**And refusing symlink traversal outright — which is what v5 said — was wrong.**
RED found it by writing the tests, and I reproduced it before acting:

```
  /var  →  private/var      lrwxr-xr-x  root  wheel
  /tmp  →  private/tmp      lrwxr-xr-x  root  wheel
  /etc  →  private/etc      lrwxr-xr-x  root  wheel
  /                         drwxr-xr-x  root  wheel
```

macOS's own standard layout puts symlinks in the path of `/var`, `/tmp` and
`/etc` — and every journey in this repo stages its configuration under
`/var/folders/…`, so the rule refused 161 existing tests as well as any user
whose configuration lives under an ordinary system path. It refused them over
links no unprivileged attacker can retarget, which is the tell: **symlink-ness
was never the property that mattered.** Mutation safety was, exactly as round
four established for directories, and it applies to a link for the same reason.
Five rounds of review did not catch this because Albus cannot see the disk.

**Root is out of scope, and saying so is the honest part.** "No other party can
mutate" is not establishable against a privileged attacker by any combination of
ownership, mode and ACL. ADR 002 already excludes the same-UID adversary; this
design states plainly that it excludes the privileged one too, rather than
implying that permission bits prove more than they do.

**The configuration file gets its own predicate, not just a safe name.** Round
four, finding 2, and it is the sharper of the two: v4 protected `config.toml`'s
*entry* and said nothing about its *bytes*. With group and other search
permitted on the directory — which the same round asked for — a mode-0666
`config.toml` is writable by another account, and configuration decides which
backends exist and which credentials are referenced before any tool is served.

```
  THE CONFIGURATION FILE, on the descriptor its bytes come from
    regular file, final symlink refused
    effective UID owns it
    owner read present
    NO GROUP OR OTHER WRITE, and no ACL entry GRANTING a right to another
    group and other READ permitted — confidentiality of configuration is a
      separate question from integrity of it, and this predicate is integrity
```

And the same historical limit applies here as everywhere: current metadata
cannot prove the file was never rewritten while it was exposed. Recovery is
restoring trusted contents into a *fresh inode* before restart, never `chmod`.

**Distinct inodes, not distinct names.** Round four, finding 4: `config.toml`
and `.env` can be two hard links to one inode — different basenames, no symlink,
every predicate satisfied, and one set of bytes expected to be valid TOML at
start-up and valid credential grammar at resolution. So the invariant is object
identity: cowork retains the configuration file's `(st_dev, st_ino)` and refuses
before parsing if a successfully opened `.env` matches it. The basename rule
stays as the cheap obvious case, and stops claiming to prove separation.

The default install — `/Users/<you>/.cowork/config.toml` — passes every clause
without the user knowing they exist. A shared location does not, and says why.

### Then, one pinned directory, and everything through it

The configuration directory is acquired by that walk, validated, and **held for
the process lifetime** with `O_CLOEXEC`; the configuration is read through it and
`.env` is opened with `openat` relative to the same descriptor. This is the
repo's existing idiom — `Standing.swift` and `WorkerDeclaration.swift` already
hold directory descriptors and `openat` through them.

```
  THE DIRECTORY, at start-up AND re-established at every resolution
    effective UID owns it                 not "the user" — the account cowork
                                          runs as
    it is a directory                     established on the descriptor
    owner read and search present         the openat below needs them
    NO GROUP OR OTHER MUTATION            write — and therefore create, rename
      bit, and no ACL granting it         and delete — is the capability that
                                          decides which inode `.env` names
    group or other READ or SEARCH is      round three, finding 10: a mode-0755
      permitted                           project directory holding private
                                          files is not the threat, and refusing
                                          it would make custom locations
                                          unusable for no security gain

  THE FILE, at EVERY resolution, through that directory descriptor
    openat(dir, ".env", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    effective UID owns it                 round three, finding 4 — v3 dropped
                                          this by accident while the outcome
                                          table still said wrong owner is
                                          untrusted. Restored, and load-bearing
    a REGULAR file                        a FIFO at 0600 passes a mode test and
                                          blocks the credential path for ever
    owner read REQUIRED                   owner write permitted, owner execute
                                          forbidden: `0400` and `0600` are
                                          trusted, `0700` is not
    no group or other bit at all          stricter than the directory, and
                                          deliberately: this object holds the
                                          secret rather than merely naming it
    no ACL entry granting another party a right

  SIZE IS NOT PART OF TRUST — round three, finding 6. An oversized but
  otherwise perfect file was landing in two outcomes at once. Trust covers
  identity, type, ownership, permissions, ACL and links; size and grammar are
  admissibility, and they are evaluated after it.
```

**What none of this establishes, and the three rules that follow from that.**
The measurement above proved metadata cannot speak about history. Round three
applied the same lesson to the namespace and to ordinary editing, and both land:

```
  ⚠ AN EXPOSED FILE IS RECOVERED BY REPLACING THE INODE, NEVER BY CHMOD.
    A party that had it open keeps writing to it, and cowork sees 0600.

  ⚠ AN EXPOSED DIRECTORY IS RECOVERED BY REPLACING IT *AND RESTARTING*.
    While a directory is mutable by another party, `.env` can be renamed to
    point at a different, perfectly private, perfectly valid file — no write
    access to either file's bytes required. Tightening the directory
    afterwards cannot prove that did not happen. And because cowork holds the
    OLD directory descriptor on purpose, putting a fresh directory at the
    same pathname does not reach the running process: it goes on reading the
    old one. Replacement plus restart is the only recovery that earns a new
    trust observation. Re-checking the predicate each resolution catches the
    careless case; it cannot catch the deliberate one.

  ⚠ ATOMIC REPLACEMENT IS A PRECONDITION ON WRITERS, NOT A COWORK GUARANTEE.
    Round three, finding 9 established that a descriptor is not a snapshot.
    Round four, finding 6 caught v4 turning that into an imperative — "every
    write replaces the inode" — as though saying it made it so. Cowork is a
    reader. It has no mechanism to make an editor behave, and by its own
    standard a rule nothing can enforce is not a rule.

    So: cowork guarantees coherent generation selection only when a writer
    replaces `.env` atomically — a complete fresh file, renamed into place.
    In-place mutation is UNSUPPORTED, and a dispatch that reads through it
    may observe `absent`, `malformed`, or whatever bytes were actually
    there. That is a statement about the protocol, not a promise about the
    outcome.
```

**A preflight fault refuses service.** It is not noted and served around: the
same treatment ADR 005 clause 2 gives a configuration cowork cannot read, and
the reason preflight is worth having at all.

**Preflight runs only when the file could actually answer.** Round one, finding
5 and round two, finding 8. Preflight exists so an operator learns at start-up
rather than hours in, and it grants nothing. It runs **iff at least one loaded
`env:NAME` reference returns absent from the launch-environment source, under
the same empty-value rule used at resolution.** Not "the configuration mentions
`env:`" — under this design's precedence, a name the environment already
supplies can never reach the file, and refusing service over it would be the
foot-gun round one found wearing a smaller hat.

## The five outcomes, ordered — because names alone are not a partition

Round two, finding 5 gave them one vocabulary. Round three, finding 6 showed
that was not enough: an oversized file that is *also* group-readable satisfied
two of them, and nothing said which wins. **Five names plus an evaluation
order** is the partition; the order is the part that makes it one.

```
  0  RE-ESTABLISH THE PINNED DIRECTORY'S TRUST — round five, finding 2. The
     design required this check and then left it out of the exhaustive order,
     which is how a required step becomes an optional one
        a positive violation           → UNTRUSTED
        cannot inspect it              → UNAVAILABLE
  1  acquire the entry, through the pinned directory
        no such entry                  → ABSENT
        the entry is a symlink,
        O_NOFOLLOW refused it          → UNTRUSTED
        any other acquisition failure  → UNAVAILABLE
  2  query metadata on that descriptor
        the query itself failed        → UNAVAILABLE
  3  the trust predicate, ON THE DESCRIPTOR
        any violation, however many    → UNTRUSTED   (one answer, not several)
        ⚠ a file the effective UID CANNOT OPEN never reaches this step. It
          answers UNAVAILABLE at step 1, because cowork established that it
          could not acquire the object and nothing about the object. Deciding
          it from a path-level `stat` instead would reintroduce the very race
          the descriptor predicate exists to remove — and one consequence
          follows: on a single-account machine, OWNERSHIP CANNOT BE ISOLATED.
          Anything unowned that cowork can open necessarily has a group or
          other bit set, which makes it untrusted for a different reason
  4  size
        beyond the ceiling             → OVERSIZED
  5  the bounded read
        I/O failed                     → UNAVAILABLE
        byte ceiling + 1 exists        → OVERSIZED
  6  parse the WHOLE file              → MALFORMED on any violation
  7  the requested name                → its value, or ABSENT
```

**Trust dominates.** A file that is both untrusted and oversized is
`untrusted`, because the earlier question is the more serious one and because a
reader should never have to ask which of two answers they got.

The distinction that earns its place is `unavailable` versus `untrusted`. "I
could not read it" and "it is not to be trusted" are different claims, and only
one of them is about the file.

**And step 6 is the whole file, before step 7 answers.** Round three, finding 7:
a per-line pipeline with no commit rule lets a streaming implementation return
`KEY=good` from line one and never see the broken line two, while a whole-file
implementation refuses — both obeying the same prose. Parsing is transactional:
every line is validated and the duplicate-name invariant is checked across all
of them **before** any value is returned. The seen-name set is maintained right
after name validation and before empty-value collapse, so `KEY=` followed by
`KEY=good` is a duplicate and therefore malformed, rather than one assignment
quietly disappearing and the other being accepted.

## The numbers, and who owns them

```
  the file       65_536 raw bytes INCLUSIVE — accept exactly 65_536, refuse
                 65_537. `Standing.ceilingBytes` already, so it is one number
                 to remember rather than two. BOM, CR and newline bytes count,
                 because they are what consumes the I/O

  ENFORCED BY THE READER, not by fstat — round two, finding 4. Read at most
  ceiling + 1 bytes and fail the moment byte 65_537 exists. An fstat size is
  not a bound, because the inode can grow after it is measured

  AND IT IS AN EARLY READ-AVOIDANCE CHECK, NEVER AN EARLY OUTCOME — round
  four, finding 5. Calling it an "early refusal" let one implementation
  return `oversized` from st_size while another, following the ordered
  partition, returned `untrusted` for the same hostile-ACL file. A large
  st_size may be remembered and may skip the read; it cannot win the answer
  until every trust check, ACL inspection included, has passed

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
  11  if the value is AT LEAST TWO BYTES and its first and last byte are the
      same quote — ASCII `"` or `'`, those two and no others — strip exactly
      that one pair — and do NOT trim the
      interior again. A quote that does not form such a pair is ordinary value
  12  an empty value after all of this is ABSENT, matching what
      `EnvironmentCredentials` already does with an empty variable
```

**Two bytes, and round three's finding 12 is why.** `TOKEN="` has a first byte
and a last byte that are the same byte, so "first and last are the same quote"
was literally true of a value with no pair in it — and three implementations
could reasonably read it as a literal quote, as empty, or as malformed. With the
length rule: `TOKEN="` is the one-character secret `"`, and `TOKEN=""` is empty
and therefore absent.

**There is no inline-comment syntax, and no interpolation syntax either.** Round
two, finding 6 caught the first draft claiming both that every `#` after the `=`
is value and that a comment after a value is refused. Round three, finding 8
caught the identical shape a second time: `${OTHER}` was declared refused, and
not one of the twelve steps could refuse it — it is bounded, UTF-8, NUL-free,
validly named, and non-empty. The same fix serves both:

```
  EVERY BYTE AFTER THE FIRST `=` IS VALUE. `#`, `$`, `{` and `}` included.
    TOKEN=secret # rotate-me   a secret ending in " # rotate-me"
    TOKEN=${OTHER}             a secret that is literally ${OTHER}
  Nothing is expanded, nothing is stripped, and no claim to refuse either
  shape survives — a rule a parser cannot enforce is not a rule.
```

```
  REFUSED as malformed
    a value holding CR or LF  MEASURED, and the reason is worse than it looks:
                              `URLRequest.setValue` silently DISCARDS an
                              assignment whose value holds CR or LF and leaves
                              the previous header in place. A credential
                              carrying either can never be transmitted, and
                              proceeding would send something other than what
                              the user configured — silently. Refused instead
    a duplicate name          two answers to one question. The TOML reader
                              already refuses a duplicate key
    an invalid name           [A-Za-z_][A-Za-z0-9_]*, ≤ 256
    a line with no `=`        neither comment, blank, nor assignment: a typo
    a NUL byte, bad UTF-8

  NOT SUPPORTED, and simply absent from the grammar rather than "refused"
    multi-line values — there is no continuation syntax, so a value ends at
    the newline and a second line is its own line, valid or malformed on its
    own terms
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
