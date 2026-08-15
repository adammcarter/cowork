import Darwin
import Foundation

/// `retention.sealed_bytes_total`, enforced.
///
/// One of the two rules that ever delete a transcript, and the only one that is
/// about the DISK. `SealedTranscriptAge` is the other and it is about TIME; it
/// runs first, so the quota only ever chooses from what age left behind. There
/// is still no `purge` tool — that would make losing evidence a deliberate act —
/// and still no schedule: both rules run when work happens, at a seal and at a
/// startup, so a records root nobody touches keeps everything it has.
///
/// **Only the output bytes die.** Nothing here touches a dispatch record, so
/// `list` and `status` answer a purged dispatch exactly as they did before it
/// was purged. Only `output` changes its answer, and it already knows how to
/// give it: a sealed generation whose file it cannot find is `purged` /
/// `generation_deleted`, in those words, rather than an empty transcript or the
/// end of a traversal.
///
/// Two facts shape the whole of it, and both were established against the code
/// and the platform rather than reasoned about:
///
/// ```
///   THERE IS NO CLOCK        was true when the counter was chosen, and the
///                            counter is still what "the oldest" means here. A
///                            DispatchID is a random v4 UUID carrying no
///                            ordering, and the only number that was within
///                            reach — the filesystem's — is one `touch` away
///                            from making any generation immortal or the first
///                            victim. A manifest now records the second it was
///                            sealed at, and the quota still does not sort by
///                            it: a seal time is a machine's own clock, and an
///                            ORDER is what a ceiling needs. What that time is
///                            for is the age rule, which keeps rather than
///                            deletes whenever it cannot trust it.
///
///   UNLINK FREES NOTHING     while any reader still holds the file, and cowork
///                            cannot see who does. So usage is MEASURED from
///                            what the filesystem reports about the files that
///                            are there, never credited to a ledger at unlink —
///                            a ledger would admit capture the disk cannot
///                            hold, and would be cowork stating a fact it has
///                            not established.
/// ```
enum SealedOutputQuota {
    /// Where the root-wide claim lives. Beside the dispatch directories and
    /// hidden, like `.committed` and `.epochs`, so nothing that enumerates the
    /// root can mistake it for a dispatch. Identifiers are minted with a `d_`
    /// prefix, so this name can never collide with one.
    static let claimName = ".output.claim"

    /// Run `body` with this records root claimed for one sealer, machine-wide.
    ///
    /// The claim covers the WHOLE of measure-mint-write-publish-reclaim, and
    /// that span is the point. Two cowork servers share one records root and
    /// one disk: with the claim held only around the reclaim, both would read
    /// the same usage, both would select overlapping generations, and each
    /// would credit itself for the same freed bytes — one ceiling each is not a
    /// ceiling. It has to cover the write too, because a seal order is minted
    /// from what is on the disk and two sealers reading one maximum would mint
    /// one number twice.
    ///
    /// `nil` when the claim could not be taken at all, and the caller fails the
    /// seal on it. Fail closed, exactly as every other lock here does: a sealer
    /// that proceeded because it could not take the claim is the second purge
    /// the claim exists to refuse.
    static func claimed<T>(root: URL, _ body: () -> T) -> T? {
        try? RecordLock(claiming: root, file: root.appendingPathComponent(claimName))
            .withExclusion(body)
    }

    /// One file occupying the ceiling.
    struct Occupant {
        let file: URL
        /// What the FILESYSTEM says it takes, read now rather than remembered.
        let bytes: Int
        /// Where it falls in the order cowork sealed its generations, or `nil`
        /// for a file that carries no ordering at all.
        let sequence: Int?
        /// What version of the manifest shape it carries, or `nil` for a file
        /// carrying no readable manifest. The age rule reads it, because a
        /// version is the SCOPE of a shape: the same field name under a version
        /// this build did not write may not mean what this build means by it.
        let version: Int?
        /// The second it says it was sealed at, or `nil` for a manifest that
        /// records none. Never the filesystem's time, which is one `touch`
        /// away from anything at all.
        let sealedAt: Int?
        /// Whether the RECORD this generation belongs to still carries evidence
        /// nobody has resolved — a containment, persistence or output fault, or
        /// a dispatch that has not ended at all.
        ///
        /// ADR 020 clause 12 and ADR 021 clause 15 both say the same thing in
        /// their own words: *"retention cleanup is not allowed to erase
        /// unresolved evidence"*. Until 2026-08-15 neither sweep read it. They
        /// ordered by seal sequence and by age alone, so **the transcript
        /// somebody was going to need was deleted by exactly the rule that
        /// deletes a routine success** — a dispatch that ended `containment:
        /// fault` was reclaimed the moment it happened to be the oldest.
        let holdsUnresolvedEvidence: Bool
        /// Whether a reader could ever reach it. A `.g_….partial` left behind
        /// by an interrupted seal is referenced by nothing and readable by
        /// nobody, and is occupying the ceiling exactly as much as a published
        /// generation.
        let published: Bool

        /// Oldest first — and worthless before merely old.
        ///
        /// A partial goes before any transcript somebody could still ask for,
        /// because nothing references it and no `output` call can ever serve
        /// it. Under the claim there is no live seal to own one, so every
        /// partial found here was left by a crash.
        ///
        /// A published generation carrying no order was sealed by a build that
        /// recorded none, which means it was sealed before this one ran: older
        /// than everything carrying a number. That is a fact about which build
        /// wrote it rather than a guess about when.
        ///
        /// The path breaks a tie, so two files that cannot be told apart are
        /// still reclaimed in one settled order rather than whichever the
        /// directory happened to list first.
        var reclamationOrder: (rank: Int, sequence: Int, path: String) {
            guard published else { return (0, 0, file.path) }
            guard let sequence else { return (1, 0, file.path) }
            return (2, sequence, file.path)
        }
    }

    /// Every file occupying the ceiling right now, measured from the filesystem.
    ///
    /// The design's own place and nowhere else: `<records>/<id>/output/`, beside
    /// the record and never inside a caller-supplied workspace. Hidden names are
    /// NOT skipped here, unlike every other walk of this root — a partial takes
    /// up the disk whatever it is called, and a ceiling that could not see one
    /// would be a ceiling a crashed seal can quietly raise.
    static func occupants(under root: URL) -> [Occupant] {
        let manager = FileManager.default
        guard let dispatches = try? manager.contentsOfDirectory(atPath: root.path) else {
            return []
        }
        var found: [Occupant] = []
        for dispatch in dispatches {
            let home = root.appendingPathComponent(dispatch).appendingPathComponent("output")
            // The store's own `.committed` and `.epochs` have no `output/` in
            // them, so they fall out here rather than needing a name check.
            guard let names = try? manager.contentsOfDirectory(atPath: home.path) else { continue }
            // ONCE PER DISPATCH, not once per generation: the answer is a
            // property of the record, and a sweep that re-read it for every
            // file would pay the decode again for nothing.
            let unresolved = holdsUnresolvedEvidence(
                at: root.appendingPathComponent(dispatch))
            for name in names {
                let file = home.appendingPathComponent(name)
                // `lstat`, never `stat`. A symlink occupies a link's worth of
                // this root and nothing more, so following one would both
                // overstate the ceiling and aim the unlink at a file that is
                // not cowork's to remove.
                var status = stat()
                guard lstat(file.path, &status) == 0,
                      (status.st_mode & S_IFMT) == S_IFREG else { continue }
                // A partial's header is not read at all. Nothing references it
                // and no `output` call can ever serve it, so the quota takes it
                // ahead of every transcript somebody could still ask for and
                // the age rule — which judges only what a manifest says — has
                // nothing to judge. Neither answer could change for reading it.
                let published = !name.hasPrefix(".")
                let manifest = published ? OutputGeneration.manifest(at: file) : nil
                found.append(Occupant(file: file, bytes: Int(status.st_size),
                                      sequence: manifest?.sequence,
                                      version: manifest?.version,
                                      sealedAt: manifest?.sealedAtUnixSeconds,
                                      holdsUnresolvedEvidence: unresolved,
                                      published: published))
            }
        }
        return found
    }

    /// Whether the record in this dispatch's directory still holds evidence
    /// nobody has resolved.
    ///
    /// Read from the record and nowhere else, and the two absences are
    /// deliberately opposite answers:
    ///
    /// ```
    ///   no record at all    reclaimable — output referenced by nothing is not
    ///                       evidence OF anything, and holding it for ever
    ///                       would make the ceiling unenforceable against junk
    ///   a record cowork
    ///   cannot decode       HELD — that is itself an unresolved persistence
    ///                       problem, and deleting on the strength of not
    ///                       understanding a file is exactly backwards
    /// ```
    ///
    /// `persistence_uncertain` is held as well as `persistence_fault`: the
    /// clause's own title says UNRESOLVED evidence rather than faulted
    /// evidence, and "the disk could not promise this survived" is precisely
    /// unresolved.
    static func holdsUnresolvedEvidence(at directory: URL) -> Bool {
        let file = directory.appendingPathComponent("record.json")
        guard let bytes = try? Data(contentsOf: file) else { return false }
        guard let record = try? JSONDecoder().decode(StoredEvidence.self, from: bytes) else {
            return true
        }
        return record.holdsUnresolvedEvidence
    }

    /// The four fields this question needs, and not one more.
    ///
    /// Deliberately NOT the store's own `Stored` shape. A sweep has no business
    /// failing because a field it never reads changed, and decoding the whole
    /// record to ask one question would couple retention to every future schema
    /// edit. Every field is optional and an absent one reads as unresolved, so
    /// a record from a build that did not write it is HELD rather than deleted.
    private struct StoredEvidence: Decodable {
        let state: String?
        let containment: String?
        let settlement: String?
        let capture: CaptureFace?

        /// `capture` is an enum with associated values on the way in; all this
        /// needs is whether the tag says fault.
        struct CaptureFace: Decodable {
            let fault: Bool
            init(from decoder: Decoder) throws {
                let container = try decoder.singleValueContainer()
                let text = (try? container.decode(String.self))
                    ?? (try? container.decode([String: String].self))?.keys.first
                    ?? ""
                fault = text.contains("fault")
            }
        }

        var holdsUnresolvedEvidence: Bool {
            guard let state, DispatchState(rawValue: state)?.isTerminal == true else { return true }
            if containment == "fault" { return true }
            if settlement == "persistence_fault" || settlement == "persistence_uncertain" {
                return true
            }
            if capture?.fault == true { return true }
            return false
        }
    }

    /// What the sealed generations occupy on this root, in bytes.
    static func usage(_ occupants: [Occupant]) -> Int {
        occupants.reduce(0) { $0 + $1.bytes }
    }

    /// The order the next seal writes into its manifest.
    ///
    /// Derived from what is on the disk rather than held in a counter of its
    /// own, so there is no second durable object to lose, roll back, or
    /// disagree with the generations it is meant to order — the same argument
    /// that made a generation one self-describing file instead of a directory
    /// of segments. It only ever has to order the generations that COEXIST, so
    /// starting again from the highest survivor is not a gap; it is the whole
    /// of what the number is for.
    ///
    /// Only correct under the claim, which is where it is called from.
    static func nextSealOrder(under root: URL) -> Int {
        (occupants(under: root).compactMap(\.sequence).max() ?? 0) + 1
    }

    /// Take the sealed generations back under the ceiling, oldest first, and
    /// answer with what is left occupying it.
    ///
    /// **One pass and never a loop.** Every removal is subtracted from a usage
    /// the filesystem reported before it, and the pass ends when the candidates
    /// do. A build that went round again on a ceiling nothing can satisfy would
    /// stop answering, which is what a single dispatch larger than the whole
    /// ceiling would produce — and there, cowork answering in bounded time
    /// matters more than which of the three live answers it gives.
    ///
    /// What is subtracted is what this root will REPORT next time it is
    /// measured, which is a fact. It is not what the disk gave back, which is
    /// not cowork's to state: the spike measured an unlink freeing nothing at
    /// all while a reader held the file, and the reader was a process outside
    /// cowork that cowork can neither see nor lease.
    @discardableResult
    static func reclaim(under root: URL, ceiling: Int) -> Int {
        let occupants = occupants(under: root)
        var usage = usage(occupants)
        guard usage > ceiling else { return usage }
        for occupant in occupants.sorted(by: { $0.reclamationOrder < $1.reclamationOrder }) {
            guard usage > ceiling else { break }
            // ADR 020 clause 12, ADR 021 clause 15. Held rather than deleted,
            // and the ceiling goes unmet rather than the evidence going: a
            // ceiling is a disk policy and this is somebody's only account of
            // what went wrong. The returned usage is what the root will still
            // report, so a caller that cares can see the ceiling was not
            // reached — silence there would be its own quiet failure.
            if occupant.holdsUnresolvedEvidence { continue }
            let removed = occupant.file.withUnsafeFileSystemRepresentation { path -> Bool in
                guard let path else { return false }
                return Darwin.unlink(path) == 0
            }
            // A file that would not go is passed over rather than retried. The
            // next candidate is the next-oldest generation, and a pass that
            // stopped at the first refusal would leave the ceiling unenforced
            // for one unremovable file.
            if removed { usage -= occupant.bytes }
        }
        return usage
    }
}
