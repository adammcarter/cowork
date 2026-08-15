import Darwin
import Foundation

/// `retention.ttl_seconds`, enforced.
///
/// The second reason cowork deletes a transcript, and its reach is exactly the
/// quota's: the sealed generation, and nothing else. The dispatch record, its
/// task text and its verdict survive, and `output` answers `purged` /
/// `generation_deleted` in the words it already uses when the quota reclaims
/// something — an age deletion and a size deletion take the same thing, and a
/// caller has nothing to do differently about either.
///
/// **Best effort on the machine's own clock, and no deadline.** Nothing here
/// wakes up: the sweep runs when work happens — at seal, and at startup — so a
/// records root nobody touches never expires. A badly wrong clock could delete
/// something recent, and cowork cannot detect that. Both are said in the config
/// help rather than implied, because the alternative is a key that reads as a
/// promise the code cannot keep.
///
/// **Three ways a generation is skipped, each skipped rather than guessed at:**
///
/// ```
///   no timestamp      a manifest older than version 3 — nothing to compare
///   a newer manifest  a version this build did not write, whose field may not
///                     mean the same thing
///   a nonsense time   in the future, or before cowork v2 existed
/// ```
///
/// Every one of them has a plausible wrong answer and every wrong answer is a
/// deletion: an absent time read as the epoch makes every old manifest instantly
/// expired; a newer version's field read as though it were this one's deletes on
/// a meaning cowork does not know; a future time subtracted the wrong way round
/// expires immediately. Skipping costs a root some bytes it might have
/// reclaimed. Guessing costs a user their transcript, and the worst realistic
/// failure here was chosen to be the first one.
/// Public for one caller and one moment: the startup sweep, which happens
/// before there is a registry to ask. Everything else about it is internal —
/// the seal's sweep runs from inside `OutputGeneration.seal`, under the claim
/// it already holds.
public enum SealedTranscriptAge {
    /// The second before which no generation on this disk can honestly have
    /// been sealed: 2026-01-01T00:00:00Z.
    ///
    /// A real date rather than a feeling — comfortably before the first cowork
    /// v2 commit, and unambiguously nonsense as a seal time. What it catches is
    /// the epoch, a zeroed field, and a clock that came up before it was set.
    static let coworkV2Began = 1_767_225_600

    /// Whether this occupant's transcript is older than `age`, or `false` for
    /// one this sweep may not judge at all.
    ///
    /// `now` is passed in rather than read here so one sweep judges every
    /// generation against one moment: a walk that re-read the clock per file
    /// would compare two generations against two different nows.
    static func expired(_ occupant: SealedOutputQuota.Occupant,
                        olderThan age: Int, now: Int) -> Bool {
        // Exactly the version this build writes. Below it there is no time to
        // read; above it the field may be spelled the same and mean something
        // else, and a build that read it anyway would delete on a guess.
        guard occupant.version == OutputGeneration.currentVersion,
              let sealedAt = occupant.sealedAt else { return false }
        // A time no generation on this disk can honestly carry. Something is
        // wrong with a clock and cowork cannot tell which end, so it keeps.
        guard sealedAt >= coworkV2Began, sealedAt <= now else { return false }
        return now - sealedAt > age
    }

    /// Delete every published generation under `root` whose seal time is past
    /// `age`, and leave everything this sweep cannot judge exactly as it found
    /// it.
    ///
    /// Only correct under the claim, which is where both callers take it. The
    /// claim is the quota's and it is shared on purpose: one sweep deletes for
    /// two reasons, and two claims would be two sweeps able to choose the same
    /// generation.
    ///
    /// A file that would not go is passed over rather than retried, for the
    /// reason the quota passes one over: the next candidate is another expired
    /// generation, and a pass that stopped at the first refusal would leave the
    /// age unenforced for one unremovable file.
    static func expire(under root: URL, olderThan age: Int,
                       now: Int = Int(Date().timeIntervalSince1970)) {
        for occupant in SealedOutputQuota.occupants(under: root)
        where expired(occupant, olderThan: age, now: now)
            // ADR 020 clause 12, ADR 021 clause 15. An old transcript belonging
            // to a record that still carries a containment, persistence or
            // output fault is EXACTLY the one somebody will ask for, and age is
            // no reason to lose it. The quota holds the same files for the same
            // clause; this is the second door into the same room.
            && !occupant.holdsUnresolvedEvidence {
            _ = occupant.file.withUnsafeFileSystemRepresentation { path -> Bool in
                guard let path else { return false }
                return Darwin.unlink(path) == 0
            }
        }
    }

    /// The same sweep, taking the root's claim for itself.
    ///
    /// What startup calls: there is no seal here to hold the claim already, and
    /// a sweep that walked the root without one could choose a generation a
    /// concurrent seal is measuring. A claim that could not be taken sweeps
    /// nothing and says nothing — the age rule promises no deadline, so a
    /// startup that swept nothing is a startup that swept nothing, and the next
    /// seal will do it.
    public static func sweep(under root: URL, olderThan age: Int) {
        SealedOutputQuota.claimed(root: root) { expire(under: root, olderThan: age) }
    }
}
