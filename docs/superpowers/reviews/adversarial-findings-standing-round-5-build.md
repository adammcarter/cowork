# Standing instructions — round 5, BUILD

**BUILD.** V5 closes the last load-bearing hole: malformed `standing_args` is
rejected at configuration load, and `standing.offered=argv` is derived from the
argv actually launched. No remaining first-bite design objection.

## Survived

The boundaries compose: standing-capable CLI rows require cowork-controlled
wiring; the carrier lives under a records root proven outside repositories by
resolved filesystem location; fixed-path/external-config carriers are excluded;
workspace presence is irrelevant. The evidence model stops at what cowork can
establish — the carrier write and the actual argv offering — leaving worker
loading explicitly unverified.

## The implementation point to attack first: identity-safe cleanup

The spec requires cowork to remove the inode it created, never an unrelated
file that later occupies the pathname. Make the first red test deterministic:

1. Cowork creates the carrier and retains its identity.
2. After launch, replace that pathname with a different sentinel file.
3. Force settlement.
4. Assert the sentinel still exists unchanged.
5. Assert cowork does NOT report `removed`.
6. Stronger: inject the replacement BETWEEN whatever identity check the
   implementation performs and its unlink. A naive lstat → compare inode →
   unlink(path) passes the easy test and still has a TOCTOU race.

That is where an otherwise faithful implementation of this spec fails first.
