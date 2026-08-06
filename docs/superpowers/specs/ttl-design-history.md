# TTL design history — NON-NORMATIVE

Kept because the reasoning is worth more than the conclusions, and because two
review rounds each broke something worth remembering.

**Nothing here is a specification.** Where this disagrees with
`2026-08-06-ttl-design.md`, that file is right. This one exists so a reader can
see what was tried and why it failed.

## v1 — NO-BUILD

Claimed a governing rule: *a wrong clock may only ever make output live longer,
never shorter*, enforced by skipping any timestamp that is in the future or
before cowork v2 existed.

**Broken by:** a clock 91 days slow at seal — or fast at sweep — passes both
windows and deletes a fresh transcript as expired. The windows catch only wild
values; a moderately wrong clock is undetectable.

The fix that suggests itself also fails: the seal counter detects some
non-monotonic observations but **cannot establish elapsed age**. Ordering is not
duration.

## v2 — NO-BUILD

Weakened the promise to best-effort, which was right, and folded in seven other
findings — which was also right.

**Broken by its own shape.** v2 was APPENDED to v1, and v2 reverses v1 rather
than refining it. So the document held two live contracts: one saying a wrong
clock may never shorten retention and sweeps happen only at seal, the other
permitting early deletion and adding a startup sweep.

The lesson is about the pattern rather than the content. Appending versions
works while each refines the last; the moment one REVERSES an earlier one, the
current contract has to be published clean and the history moved somewhere
explicitly non-normative. Which is what this file is.
