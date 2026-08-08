# A credential file cowork reads itself

**The problem, in one line:** a `credential = "env:NVIDIA_API_KEY"` pointer
resolves only from the environment cowork happened to be launched with, so
whether a key works depends on who started the server rather than on anything
cowork can see.

Observed on this machine today. The key was in `~/.cowork/.env` beside the
config, mode 600, and cowork could not see it — a shell line had to export it
first. Start the same cowork from launchd, from a different shell, or on a host
whose profile nobody edited, and the credential is silently absent. The failure
does not look like "nobody loaded the file": it looks like a provider rejecting
a key, which is a different problem with a different fix.

**v2, after one adversarial round.** Eleven findings, four High. Nine are
adopted below and one is the user's to decide and was decided against; the
eleventh dissolved against the code and the evidence is recorded. The round
changed the shape of the thing twice — see *What round one moved*.

## What the spike found — code read, nothing thrown away

```
  ✔ THE FILE MUST SIT BESIDE THE CONFIG, NOT AT A FIXED PATH
        `~/.cowork/.env` hard-coded would make every test in the suite read
        the real user's secrets. `configurationPath` is already computed at
        the composition root, so "beside the configuration file" is free —
        and with the default config at `~/.cowork/config.toml` it IS
        `~/.cowork/.env`.

  ⚠ ADR 006 CLAUSE 3 CONTRADICTS THE OBVIOUS IMPLEMENTATION
        "Credential values are resolved at the last responsible moment."
        Reading the file at startup and holding every secret in memory for
        the process lifetime is exactly what that clause exists to stop.

  ✔ THERE IS PRECEDENT FOR REFUSING SERVICE OVER FILE PERMISSIONS
        `RecordsRootTrust.establish` refuses a records root owned by another
        account, by name, with its own exit status, before any tool is
        served.

  ✘ "ONE NEW IMPLEMENTATION, NOT A REFACTOR" — WRONG, AND ROUND ONE PROVED IT
        The spike read `protocol Credentials { func value(of:) -> String? }`
        and concluded the seam already fitted. It does not: an optional can
        say "absent" and cannot say "unreadable", "unsafe" or "malformed".
        See finding 3 below. The seam has to change.
```

## What round one moved

Two things, and both are structural rather than cosmetic:

```
  BEFORE                              AFTER
  ──────                              ─────
  permissions checked at STARTUP      startup is PREFLIGHT ONLY.
  and trusted for the whole run       authority is the descriptor that is
        │                             about to be read, checked with fstat
        └── a file created AFTER      on that same descriptor
            startup was never             │
            checked at all                └── and the "appears later" case
                                              is checked like any other

  value(of:) -> String?               value(of:) throws a typed failure
        │                                   │
        └── an unreadable file reads         └── unreadable, unsafe,
            as "no credential", which            malformed and absent are
            is cowork stating what it            four different answers and
            has not established                  the caller can tell them apart
```

## What the user decided at framing

**Cowork only.** The file resolves `credential = "env:NAME"` pointers and
nothing else. The worker-environment construction policy is unchanged: a value
reaches a child only under a name that child's own row already declares (ADR 006
clause 5). What *is* new — and round one was right that the first draft hid it —
is that the value for such a declared name may now come from the file rather
than only from cowork's own environment. A key configured for one backend still
cannot reach another.

**The launch environment wins, silently.** A name present in both resolves to
the exported value.

> **Round one, finding 4, DECLINED — and the reason, because a declined finding
> that later comes true and was never written down is the expensive kind.**
> Albus is right that this is the dangerous half of the problem it fixes: a
> stale exported key that is still *valid* bills the wrong account and produces
> no error anywhere, and cowork cannot establish that an inherited variable was
> exported deliberately for this run. The alternatives — refuse on disagreement,
> or record which source answered — were put to the user with that argument, and
> the user chose to keep the silent override. It buys per-run override by export
> and the behaviour everyone already expects from an env file. **The exposure is
> real and is accepted on purpose, not overlooked.**

The claim that this "matches every other env-file tool" is dropped. It was never
established and does not need to be: the reason is that an explicit export is
the more specific instruction.

## The file, and what makes it trustworthy

**The predicate, not a prose example.** Round one broke the first draft's rule —
"group or other *read* → refuse" — with mode `0620`: no forbidden read bit, and
another account in the group can *overwrite* the key with a different valid one.
Confidentiality was specified and integrity was not.

```
  TRUSTED, and every clause is load-bearing
    the effective UID owns it        not "the user" — the account cowork runs as
    a REGULAR file                   a FIFO at mode 0600 passes a mode test and
                                     blocks the credential path for ever
    no group or other bits AT ALL    read, write or execute. `0600` exactly
    no ACL granting another party    an extended ACL defeats a mode check
    not a symlink                    opened O_NOFOLLOW; a link is not the file
                                     whose permissions anybody checked
    within a size ceiling            an enormous regular file at a safe mode is
                                     a memory and CPU exhaustion on the launch
                                     path

  AND THE CHECK IS ON THE DESCRIPTOR THAT WILL BE READ
    open once, non-blocking, O_NOFOLLOW · fstat THAT descriptor · read THAT
    descriptor. A pathname checked and then separately opened is a different
    object's permissions applied to this object's bytes.
```

**Startup is preflight, and only preflight.** It exists so an operator learns at
start-up rather than three hours in. It grants nothing: every resolution
re-establishes trust on its own descriptor. This also fixes the case the first
draft could not see at all — a file that did not exist at startup and appears
later, which no startup check ever examined.

**And preflight only runs when it could matter.** Round one, finding 5: a
configuration naming no `env:` reference anywhere, beside a stale mode-644
`.env` nobody uses, would have taken every backend down over a file cowork would
never read a byte of. The file is expressly not configuration, so it does not
get configuration's all-or-nothing treatment. Preflight is skipped entirely
unless the loaded configuration contains at least one credential reference that
could resolve from it.

```
  where        beside the configuration file, named `.env`
               default install: ~/.cowork/.env

  absent       not an error, at startup or at resolution. no file is the
               ordinary case for someone who exports their keys or has none
```

## The format, decided rather than left to whoever writes the parser

"`NAME=value`, one per line" is where every dotenv implementation starts and
none of them agree after that. Each line below is a decision, and the ones that
REFUSE are the point: a credential that is silently the wrong bytes fails as an
authentication error, which sends the operator looking in the wrong place.

```
  ACCEPTED
    NAME=value              the ordinary case
    export NAME=value       tolerated — everyone types it out of habit
    # a comment             ignored. WHOLE-LINE ONLY: the first non-blank
                            character of the line is `#`
    <blank>                 ignored, including a whitespace-only line
    NAME="value"            matching surrounding quotes stripped, single or
    NAME='value'            double. Everyone writes them and means the inside
    NAME=a=b=c              split on the FIRST `=`; the value keeps its own
    NAME=#abc               a `#` after the `=` is VALUE, never a comment. A
                            key beginning with `#` is not a comment marker
    trailing CR             stripped. A file edited elsewhere must not produce
                            a key with an invisible \r that fails as a bad key
    a UTF-8 BOM             stripped from the first line only
    no terminal newline     the last line is still a line
    surrounding whitespace  trimmed from name and from value. A pasted key with
                            a trailing space is a frequent accident; one that
                            deliberately ends in a space is not

  REFUSED — and the failure is typed, not an absent credential
    NAME appearing twice    two answers to one question. The TOML reader already
                            refuses a duplicate key and this is the same rule
    a name that is not      [A-Za-z_][A-Za-z0-9_]* — anything else cannot be an
    a variable name         environment variable, so a pointer to it could never
                            match and accepting it quietly guarantees a mystery
    a line with no `=`      neither comment, blank, nor assignment: a typo
    a NUL byte anywhere     it cannot survive into an environment or a header
    not valid UTF-8         the bytes are not the bytes anybody typed
    larger than the ceiling refused by size before it is parsed

  ABSENT rather than empty
    NAME=                   an empty value is a variable somebody meant to set
                            and did not. `EnvironmentCredentials` already treats
                            an empty variable as unset; this matches it exactly

  NOT SUPPORTED, refused rather than half-honoured
    ${OTHER} interpolation · multi-line values · a comment after a value
```

**A parse failure never quotes the file.** Round one, finding 9: a secret on a
malformed line — `NVIDIA_API_KEY sk-live-…`, no `=` — is not yet known to be a
credential, so ADR 006 clause 7's redaction of *known* bytes cannot protect it.
A diagnostic from this parser carries the path, the line NUMBER, and the
structural fault. Never the line, never a candidate value, and a name only after
it has validated.

## The seam has to carry failure

```
  before   func value(of: CredentialReference) -> String?
  after    func value(of: CredentialReference) throws(CredentialFault) -> String?

           absent      → nil, the credential genuinely is not set
           unreadable  ┐
           unsafe      ├ → throw. Four distinct faults, and the dispatch fails
           malformed   ┘   BEFORE launch or request disclosure, saying which
```

This is round one's sharpest finding and the spike's own error. `Provider`
already throws `Unusable.credentialMissing` the moment a lookup returns nil — so
an unreadable file would have made cowork say *the credential is missing*, which
is precisely a claim it had not established. That is the rule this repo breaks
least often and it would have been broken by the obvious implementation.

### The four faults, and exactly where each case lands

A partition is only useful if every case has one home. These are the ones that
are not obvious:

```
  open fails ENOENT              → ABSENT. There is no file, which is ordinary
  open fails EACCES, EIO, …      → UNREADABLE. A file exists and cowork cannot
                                   have it, which is not the same as no file
  it is a directory, FIFO,       → UNTRUSTED. "Regular file" is a clause of the
  socket or device               → trust predicate, not a read failure
  owner, mode or ACL wrong       → UNTRUSTED
  over the size ceiling          → UNTRUSTED, decided from the descriptor's own
                                   size before a byte is parsed
  bad UTF-8, NUL, bad grammar,   → MALFORMED
  duplicate name, bad name
  unlinked after cowork opened   → NOTHING. It cannot happen: `fstat` and the
  it                               read are both on the descriptor, which holds
                                   the inode alive. This is the strongest
                                   argument for checking the descriptor rather
                                   than the path — the race has no window
```

### The numbers, taken from this repo rather than invented

```
  whole file    65_536 bytes — `Standing.ceilingBytes` exactly. A file cowork
                reads as text already has a ceiling here and a second, different
                number would be one to remember for no reason
  one line       4_096 bytes — `WorkerDeclaration.maximumFieldBytes` exactly.
                A credential longer than four kilobytes is not a credential
  a name        [A-Za-z_][A-Za-z0-9_]*, bounded by the line ceiling
```

## Dissolved against the code, with the evidence

Round one, finding 8 — resolving two names for one dispatch could mix two
generations of the file and hand a child a credential set that never existed.
Correctly flagged as a hypothesis rather than a break. It does not hold in this
build, and the reason is checkable rather than asserted:

```
  Provider.swift:37     public let credential: CredentialReference?
                        AT MOST ONE, and only a provider has one at all
  Descriptor.swift      a CLI row carries NO credential reference today
  Dispatcher.swift:961  resolved once, for that dispatch
```

One dispatch resolves at most one credential, so there is no second lookup to
race. **It becomes live the moment a CLI row gains a credential or a provider
gains a second one**, and at that point resolution must become one transaction
over one generation of the file. Written down here so the next person meets it
before the bug does.

## What it is not

```
  not configuration     it is read for values, not for decisions. A change to
                        it cannot alter which backends exist
  not a worker env      ADR 006 clause 5 stands. Only a name a row already
                        declared can reach a child
  not a secret store    no encryption, no keychain, no rotation. A 600 file
                        beside a 600 config, and cowork says so plainly
  not a fix for absence being told apart from rejection
                        ADR 006 clause 9 is a real gap and stays open. This
                        slice makes the value FINDABLE
  not a memory guarantee
                        round one, finding 10. The first draft concluded cowork
                        "never holds a secret it is not about to use"; reading a
                        whole small file holds every key in it for the length of
                        a parse. The earned claim is narrower: no file value is
                        retained for the process lifetime, and a resolved value
                        lives only as long as the dispatch needs it
```

## Why not the alternatives

| | Why it loses |
|---|---|
| Keep the shell line | It is what broke. The key's presence depends on how cowork was started, and the shell that starts an MCP server is not one anybody edits deliberately |
| Read the OS keychain | A prompt, a GUI, and an entitlement — in a stdio server with no user. The right answer eventually, the wrong one for a file that already exists at mode 600 |
| Put values in the TOML | ADR 006 clause 1 refuses it, and rightly: a config file is copied, diffed and pasted into issues |
