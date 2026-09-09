# Ledger debt framing

registry.ledger.task_and_workspace_membership — Canonical caseless task substring and exact nullable workspace filters preserve unknown membership.
- Match Straße with STRASSE and canonical decomposed accents; match exact workspace and explicit absence.
- Known false excludes even with missing task or workspace; reject empty and oversized task input.
- Missing historical task or launch facts is unknown; damaged records with another id are excluded.
- Conjoined filters over many records retain exact results.

registry.ledger.keyset_pages_survive_connections — Bound candidate decoding per page and authenticate transferable root-bound keyset continuations.
- Traverse startedAt and id order across fresh readers and stores with page-sized candidate reads.
- Refuse forged, changed-filter and foreign-root cursors; root enumeration errors are failures.
- Surface damaged candidates on their page; selective empty pages advance; new later keys may appear.
- Traverse thousands without duplicate keys and no more than max_rows record decodes per page.

records.output.seals_attest_durable_streams — Persist stream redaction counts and certify fsync before publishing a unique seal generation.
- Seal both streams after flushing; a fresh store returns generation, flushed and per-stream redaction counts.
- A failed stream flush publishes no successful seal; invalid counters refuse.
- Old ledgers report unknown generation and unflushed; empty sealed streams retain attestation.
- Concurrent stream redaction accounting remains exact.

tools.output.output_attestations — dispatch_output exposes generation, flushed, redactions and end-cause from persisted evidence.
- Render per-stream counts and durable seal identity with the ending cause.
- Do not invent a flush or generation for historical output.
- Live and empty pages retain explicit attestation states.
- Repeated pages retain one generation.

binary.live_mirror — Monitor follows bounded redacted stream bytes on each injected clock tick.
- Emit output events with newly appended stdout and stderr bytes before completion.
- Stream errors are reported; never replace a failed read with fabricated bytes.
- Do not repeat bytes; account for trimmed offsets and drain final bytes before ending.
- Bound each polling read and per-stream echo; cancellation terminates polling.

The existing wire snapshot path remains for its explicit snapshot row and tag observations. dispatch_list uses the new keyset path. Candidate budget counts nonmatches and damaged entries, so an empty page can carry a continuation. Missing historical order metadata requires reading the small ordering projection, not decoding a Record.

Monitor reads transcripts directly; mirror-store retention keys will be refused by name (decision 11) because there is no separate retained mirror store. Poll reads and stream echo have explicit bounds.

Updated existing rows: tools.listing.cursors_remain_bound_to_snapshot_and_session is replaced by tools.listing.cursors_transfer_with_exact_query, with actual fresh daemon-connection coverage. config.loading.retention_ceilings_cannot_be_negative now distinguishes supported nonnegative transcript ceilings from explicitly unsupported mirror-store ceilings. Its every-key valid fixture drops those now-refused keys; this is the configuration contract change, not an unrelated green-making input change.
