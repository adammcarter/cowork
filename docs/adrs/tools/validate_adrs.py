#!/usr/bin/env python3
"""Validate the structural and cross-reference invariants of the cowork v1 ADR set."""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

REQUIRED_SECTIONS = [
    "Status",
    "Purpose",
    "Context",
    "Decision",
    "Consequences",
    "Confirmation",
    "Provenance",
]
# One per record in `adrs/`, numbered from zero, so `range(EXPECTED_COUNT)` is
# also the contiguity check below. It is a literal rather than `len(files)`
# because the point of the check is to notice a record that was ADDED or LOST
# without anyone saying so — a count derived from the directory can never fail.
EXPECTED_COUNT = 35
# Every record must be ACCEPTED. The date is per-record and deliberately not pinned:
# records 029 and 030 were accepted a day after the rest, and back-dating them to keep
# one literal string matching would falsify when the decision was actually taken.
STATUS_PATTERN = re.compile(r"^Accepted — \d{4}-\d{2}-\d{2}$", re.M)


def parse_args() -> argparse.Namespace:
    default_root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser()
    parser.add_argument("root", nargs="?", type=Path, default=default_root)
    return parser.parse_args()


def slug(title: str) -> str:
    """A title as the set spells it in a filename.

    Apostrophes are DROPPED rather than hyphenated, which is the convention the
    set already follows: ADR 001 is `define-coworks-evidence-and-truth-model`,
    not `define-cowork-s-...`. Every other run of non-alphanumerics becomes one
    hyphen.
    """
    return re.sub(r"[^a-z0-9]+", "-", re.sub(r"['’]", "", title.lower())).strip("-")


def relative_links(text: str) -> list[str]:
    return [
        target.split("#", 1)[0]
        for target in re.findall(r"\]\(([^)]+)\)", text)
        if not re.match(r"^[a-z][a-z0-9+.-]*://", target, re.I)
        and not target.startswith("#")
    ]


def main() -> int:
    root = parse_args().root.resolve()
    adrs_dir = root / "adrs"
    errors: list[str] = []
    warnings: list[str] = []
    stats: dict[str, dict[str, int]] = {}

    files = sorted(adrs_dir.glob("*.md"))
    if len(files) != EXPECTED_COUNT:
        errors.append(f"expected {EXPECTED_COUNT} ADRs, found {len(files)}")

    numbers: list[int] = []
    titles: list[str] = []
    purposes: list[str] = []

    for path in files:
        text = path.read_text(encoding="utf-8")
        file_match = re.match(r"^(\d{3})-", path.name)
        if not file_match:
            errors.append(f"{path.name}: filename has no three-digit ADR prefix")
            continue
        number = file_match.group(1)
        numbers.append(int(number))

        title_match = re.search(r"^# ADR (\d{3}): (.+)$", text, re.M)
        if not title_match:
            errors.append(f"{path.name}: malformed title")
        else:
            if title_match.group(1) != number:
                errors.append(f"{path.name}: title number does not match filename")
            titles.append(title_match.group(2))
            # The filename SAYS SOMETHING, and it is the first thing a reader
            # of `ls adrs/` reads. ADR 021's title and purpose were rewritten
            # when ADR 029 reversed its premise; its filename kept asserting
            # `...-without-a-daemon` for another thirteen records, so the
            # directory listing stated the opposite of the decision. Nothing
            # here noticed, because nothing here was looking — the same shape
            # as this validator itself sitting unrun on four errors.
            expected = f"{number}-{slug(title_match.group(2))}.md"
            if path.name != expected:
                errors.append(
                    f"{path.name}: filename does not match its title "
                    f"(expected {expected!r})"
                )

        headings = re.findall(r"^## (.+)$", text, re.M)
        if headings != REQUIRED_SECTIONS:
            errors.append(f"{path.name}: section order is {headings!r}")

        status_match = re.search(
            r"^## Status\n\n(.+?)\n\n## Purpose", text, re.S | re.M
        )
        if not status_match or not STATUS_PATTERN.match(status_match.group(1).strip()):
            errors.append(
                f"{path.name}: status is not 'Accepted — YYYY-MM-DD' "
                f"({status_match.group(1).strip() if status_match else 'missing'!r})"
            )

        purpose_match = re.search(
            r"^## Purpose\n\n(.+?)\n\n## Context", text, re.S | re.M
        )
        if not purpose_match:
            errors.append(f"{path.name}: purpose is missing")
        else:
            purpose = " ".join(purpose_match.group(1).split())
            purposes.append(purpose)
            sentence_ends = re.findall(r"[.!?](?=\s|$)", purpose)
            if len(sentence_ends) != 1 or not purpose.endswith((".", "!", "?")):
                errors.append(f"{path.name}: purpose is not exactly one sentence")

        decision_match = re.search(
            r"^## Decision\n\n(.*?)\n\n## Consequences", text, re.S | re.M
        )
        decision_numbers = (
            [int(value) for value in re.findall(r"^(\d+)\. \*\*", decision_match.group(1), re.M)]
            if decision_match
            else []
        )
        if decision_numbers != list(range(1, len(decision_numbers) + 1)):
            errors.append(f"{path.name}: decision numbering is {decision_numbers!r}")
        if not decision_numbers:
            errors.append(f"{path.name}: contains no numbered decisions")

        for link_match in re.finditer(r"\[ADR (\d{3})\]\((\d{3})-[^)]+\)", text):
            if link_match.group(1) != link_match.group(2):
                errors.append(f"{path.name}: ADR link label and target disagree")

        if not text.endswith("\n"):
            errors.append(f"{path.name}: lacks a final newline")
        if "\t" in text:
            errors.append(f"{path.name}: contains a tab")
        if re.search(r" +$", text, re.M):
            errors.append(f"{path.name}: contains trailing whitespace")

        stats[path.name] = {
            "lines": len(text.splitlines()),
            "bytes": len(text.encode("utf-8")),
            "decisions": len(decision_numbers),
        }

    expected_numbers = list(range(EXPECTED_COUNT))
    if numbers != expected_numbers:
        errors.append(f"ADR numbering is not contiguous: {numbers!r}")
    if len(set(titles)) != len(titles):
        errors.append("ADR titles are not unique")
    if len(set(purposes)) != len(purposes):
        errors.append("ADR purposes are not unique")

    # Validate every local Markdown link in the package, not only ADR-to-ADR links.
    #
    # `superseded-v0/` is exempt. It is an archive of the eleven records this set
    # replaced, kept only because their numbers were reused and 220 comments in
    # Sources/ still cite them. It is not part of the accepted set, its links
    # deliberately reach out to the repository it documents, and editing archived
    # records to satisfy a checker would be rewriting history to keep a light green.
    for path in sorted(root.rglob("*.md")):
        if "superseded-v0" in path.parts:
            continue
        text = path.read_text(encoding="utf-8")
        for target_text in relative_links(text):
            target = (path.parent / target_text).resolve()
            try:
                target.relative_to(root)
            except ValueError:
                errors.append(f"{path.relative_to(root)}: link escapes package: {target_text}")
                continue
            if not target.exists():
                errors.append(f"{path.relative_to(root)}: broken link: {target_text}")

    combined = "\n".join(path.read_text(encoding="utf-8") for path in files)
    required_evidence = {
        "CLI and HTTP transports": "exactly two v1 transport families",
        "cancel": "`cancel(id) -> record`",
        "follow-up": "`follow_up(id, task) -> id`",
        "live message": "`send(id, message)`",
        "capabilities": "`capabilities(backend?) -> rows`",
        "configured CLI workers": "Every CLI backend is a trusted global",
        "configured endpoint workers": "A provider is declared in trusted global configuration",
        # The project grant is narrow and easy to lose again, so require both halves:
        # that a project may declare a provider, and that a collision is refused.
        "project provider collision refusal": "refused by name if its identifier collides",
        "explicit workspace": "Every dispatch makes an explicit workspace choice",
        "role tools": "Each role becomes one additive MCP tool",
        "project profile selection": "A project selects profiles through",
        "separate execution bounds": "V1 has distinct execution bounds",
        "single ordering point": "The station's lifecycle actor is the single ordering point",
        "anonymous guardian channel": "A guardian's channel is anonymous and inherited, never discoverable",
        "paged output": "`output` is paged",
        # The five subjects the first cut of this package removed. They ship, so
        # each is required evidence rather than a forbidden pattern: the set must
        # fail loudly if a later reorganisation drops one again.
        "standing instructions": "Delivery is verbatim or the dispatch is refused by name",
        "worker-declared early stop": "The terminal vocabulary gains two declared members",
        "worktree provisioning": "Provisioning is an explicit caller request",
        "worktree teardown": "Teardown has a decided answer for every terminal state",
        "project-declared providers": "A project may declare an endpoint provider",
        "reader commands": "Cowork ships two read-only reader commands",
        # Two invariants that had no home in the first cut, both of which the
        # shipping build violates today.
        "tiered ownership": "Ownership is tiered",
        "death-pipe inheritance": "A guardian inherits its own death pipe and no other descriptor",
    }
    for feature, phrase in required_evidence.items():
        if phrase not in combined:
            errors.append(f"missing v1 coverage for {feature!r}: {phrase!r}")

    # These accepted-surface shapes would contradict the supplied v1 boundary.
    # `watch` and `timeline` are absent from this list deliberately: they ship as
    # reader COMMANDS, and only a machine-readable tail contract is excluded.
    forbidden_patterns = {
        "public watch tool": r"^\s*[-*]?\s*`watch\([^`]*\)\s*->",
        "public timeline tool": r"^\s*[-*]?\s*`timeline\([^`]*\)\s*->",
    }
    for name, pattern in forbidden_patterns.items():
        if re.search(pattern, combined, re.M | re.I):
            errors.append(f"excluded v1 feature appears accepted: {name}")

    # A restored feature is not safe once its owning record says so. Six contradictions
    # survived a passing gate because ownership and the exclusion list were checked while
    # the OTHER records still described the feature as removed. These patterns are the
    # exact sentences that were wrong; each one is cheap to re-check and expensive to miss.
    contradictions = {
        "lifecycle enumerated as four terminal states":
            r"lifecycle contains `succeeded`, `failed`, `cancelled`, and `timed_out`",
        "follow_up restricted to succeeded or failed":
            r"follow_up`? requires a `succeeded` or `failed` predecessor",
        "endpoint providers still declared global-only":
            r"[Ee]ndpoint providers are declared only in trusted global",
        "early-stop states described as future work":
            r"`needs_input` and `blocked` (?:require a future|are (?:deliberately )?omitted|remain outside)",
        "readers described as excluded":
            r"(?:public )?`?watch`? and `?timeline`? readers are excluded|no accepted `watch`",
        "standing instructions described as outside v1":
            r"standing[- ]instruction[^.]{0,40}remains? outside v1",
        "worktree lifecycle described as excluded":
            r"[Pp]rovisioning, teardown, standing files[^.]*are excluded from v1",
    }
    for name, pattern in contradictions.items():
        hit = re.search(pattern, combined, re.M)
        if hit:
            errors.append(
                f"a restored feature is contradicted elsewhere in the set — {name}: "
                f"{hit.group(0)[:80]!r}"
            )

    result = {
        "root": str(root),
        "errors": errors,
        "warnings": warnings,
        "summary": {
            "adr_files": len(files),
            "accepted": sum(
                bool(STATUS_PATTERN.search(path.read_text(encoding="utf-8")))
                for path in files
            ),
            "lines": sum(value["lines"] for value in stats.values()),
            "bytes": sum(value["bytes"] for value in stats.values()),
            "numbered_decisions": sum(value["decisions"] for value in stats.values()),
        },
        "files": stats,
    }
    print(json.dumps(result, indent=2, ensure_ascii=False))
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
