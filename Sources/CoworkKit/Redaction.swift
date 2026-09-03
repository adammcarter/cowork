import Foundation

/// The values COWORK ITSELF RESOLVED, and the one marker that stands in for
/// them wherever cowork writes bytes down.
///
/// ADR 006 clause 7: before cowork persists a record, a diagnostic or a
/// retained transcript entry, it replaces an exact occurrence of a credential
/// value it resolved with an explicit redaction marker, and records that
/// redaction occurred. It never logs the value in order to prove redaction.
///
/// **This is not a secret scanner and must never become one.** Clause 8 is as
/// binding as clause 7: cowork does not claim to recognise an unrelated
/// repository secret, an encoded or transformed credential, a substring too
/// short to redact safely, or secret material a same-UID CLI read for itself.
/// The promise here is exactly one sentence wide — *the values cowork resolved
/// are not echoed back* — and a heuristic added alongside it would turn every
/// `sk-`, every long hex run and every `Bearer …` in a worker's own logs into a
/// hole, in a transcript somebody is reading to debug the thing that was
/// removed.
///
/// A value, so that a dispatch carries what it resolved from the place that
/// resolved it to the place that writes bytes, rather than a shared mutable
/// register anything on the machine could add to.
public struct CredentialRedaction: Equatable, Sendable {
    /// What a resolved value becomes.
    ///
    /// **Constant, and constant in LENGTH.** A marker that quoted the value's
    /// head would satisfy "the value is absent" and disclose the head, which is
    /// the last sentence of clause 7. A marker padded to the length of what it
    /// replaced discloses nothing directly and is worse in one way: it is an
    /// oracle a worker can read, because a worker chooses what it prints and
    /// can measure the credential it was given by measuring the hole.
    ///
    /// So two dispatches differing only in which credential cowork resolved
    /// leave two byte-identical transcripts, and that invariance is the only
    /// property a test can actually measure about disclosure.
    public static let marker = Array("[cowork-redacted-credential]".utf8)

    /// The shortest resolved value cowork will use as a pattern, in BYTES.
    ///
    /// ```
    ///   ADR 006 clause 8   "a substring too short to redact safely" is
    ///                      outside the claim, and the clause does not say
    ///                      where the floor is. Somebody has to choose.
    /// ```
    ///
    /// **Twelve**, and the reasoning rather than the taste:
    ///
    /// - Redaction is a DESTRUCTIVE edit of somebody else's evidence. Every
    ///   byte of pattern is protection; every accidental match is a hole in a
    ///   transcript a person is reading. A resolved value of `a` would turn
    ///   every worker's ordinary English into holes, and a build with no floor
    ///   destroys more than it protects.
    /// - Twelve bytes is past the length of essentially every English word a
    ///   worker prints, so an accidental match stops being something you can
    ///   reason about and becomes something you can price: over an alphabet
    ///   even as small as hexadecimal there are 2^48 twelve-byte strings, and a
    ///   collision inside one dispatch's output is not a thing that happens.
    /// - It is far below the length of any credential a real provider issues —
    ///   an OpenAI-style key is around fifty bytes and an Anthropic-style one
    ///   around a hundred — so the floor never refuses to protect a credential
    ///   anybody actually holds. It only refuses to protect a "credential" that
    ///   is a word.
    ///
    /// A value below the floor is not redacted AT ALL and no redaction is
    /// claimed for it, which is the honest report: cowork did nothing, and
    /// clause 8 says so in the ADR's own voice.
    public static let shortestPattern = 12

    /// The values to replace, longest first, de-duplicated.
    ///
    /// Longest first so that a value which is a suffix or a prefix of another
    /// cannot win a match the longer one should have had — a shorter pattern
    /// matching first would leave the remainder of the longer value in the
    /// output.
    let patterns: [[UInt8]]

    /// Nothing to replace. The one this build uses wherever no credential was
    /// resolved, and the case that costs the capture path exactly nothing.
    public static let none = CredentialRedaction(values: [])

    /// The one construction site for a dispatch's resolved credential.
    ///
    /// Both transports obtain a `String?` meaning the same thing — the one
    /// value cowork resolved for this launch, or nil — and both used to wrap
    /// that optional themselves:
    ///
    /// ```
    ///   process path    Descriptor.resolvedCredential, after the value
    ///                   has been placed in the child's environment
    ///   endpoint path   Provider.resolvedCredential, after the value
    ///                   has been written into the request
    /// ```
    ///
    /// The two paths RESOLVE in different places and FREEZE in different
    /// places, and that difference is real. What is not real, and what a
    /// second `init(values:)` call site would keep pretending, is that they
    /// DERIVE a redaction differently. A fix to how a resolved optional
    /// becomes a `CredentialRedaction` is made once and applies to both. A
    /// third transport that constructed its own would be the next copy of the
    /// comment this method retired: "redacted here rather than inheriting a
    /// fix made over there."
    ///
    /// `nil` is no redaction, which is `none`: cowork resolved nothing, so
    /// there is nothing clause 7 asks it to replace. `init(values:)` remains
    /// the public constructor for a list, because the longest-first rule is
    /// tested with more than one value and no dispatch currently produces
    /// more than one.
    public static func resolved(_ credential: String?) -> CredentialRedaction {
        credential.map { CredentialRedaction(values: [$0]) } ?? .none
    }

    /// Build a redaction over the values cowork resolved.
    ///
    /// Everything too short is dropped HERE, once, so no other layer has to
    /// remember the floor exists.
    public init(values: [String]) {
        var seen: Set<[UInt8]> = []
        var kept: [[UInt8]] = []
        for value in values {
            let bytes = Array(value.utf8)
            guard bytes.count >= Self.shortestPattern, seen.insert(bytes).inserted else {
                continue
            }
            kept.append(bytes)
        }
        patterns = kept.sorted { $0.count > $1.count }
    }

    public var isEmpty: Bool { patterns.isEmpty }

    /// The longest pattern, which is the size of the window a stream has to
    /// hold back before it can publish a byte.
    var longest: Int { patterns.first?.count ?? 0 }

    /// The same replacement over bytes that have ALL arrived.
    ///
    /// The streaming redactor's carry exists because a worker chooses where to
    /// pause, and a value written in two deliveries must not slip between them.
    /// A caller holding the whole of what a program said has no such boundary
    /// to defend, so this is `consume` immediately followed by `flush` — the
    /// same patterns, the same marker, the same resume-at-the-match rule, and
    /// no window to get wrong.
    ///
    /// Its own method rather than the two calls at each site, because "consume
    /// then flush" is a sequence somebody eventually writes as just the first
    /// half — and the half that is missing is the tail, which is exactly where
    /// a value a program appended last would be.
    public func applied(to bytes: Data) -> Data {
        guard let redactor = CredentialRedactor(self) else { return bytes }
        var published = redactor.consume(bytes)
        published.append(redactor.flush())
        return published
    }
}

/// One channel's replacement, performed on the way IN, across chunk boundaries.
///
/// **The chunking of a worker's writes is an implementation detail, and it must
/// not be a way through the rule.** A redactor that matched within one delivery
/// and published the result cannot see a value written in two pieces with a
/// pause between them — both pieces are harmless on their own and the file on
/// disk holds the whole thing. So this machine keeps a CARRY: after each
/// delivery it publishes everything it can decide and holds back the last
/// `longest - 1` bytes, which is exactly the window in which a pattern could
/// still be completed by bytes that have not arrived yet.
///
/// ```
///   arrive  ─►  carry ++ delivery  ─►  scan up to (count - longest + 1)
///                                       │                     │
///                                  published            held back
/// ```
///
/// The cost is that a live mirror is a few bytes behind, and that cost was
/// chosen: a mirror slightly stale is worth a mirror that cannot be made to
/// spell a credential by a worker choosing where to pause. Nothing is lost —
/// `flush()` publishes the carry when the channel ends, so the retained
/// transcript is whole.
///
/// **Bytes, never `String`.** A `CapturedSource`'s bytes are raw by contract: a
/// byte that is not valid UTF-8 arrives verbatim, and decoding to search would
/// replace it irreversibly. Everything here is `UInt8`.
///
/// Not `Sendable` and not locked: it is owned by one `CaptureRing` and touched
/// only under that ring's own lock.
final class CredentialRedactor {
    private let patterns: [[UInt8]]
    private let longest: Int
    /// Which bytes any pattern can BEGIN with.
    ///
    /// The whole of the per-byte cost in the ordinary case, where nothing
    /// matches: one array lookup per byte, and no comparison at all. The lock
    /// this runs under is the same lock the descriptor's read handler holds, so
    /// slow work here fills the kernel pipe and changes the worker being
    /// observed.
    private let opens: [Bool]
    /// What has arrived and not yet been published.
    private var carry: [UInt8] = []
    /// How many occurrences have been replaced on this channel.
    private(set) var count = 0

    /// `nil` when there is nothing to replace, so a capture with no resolved
    /// credential keeps its exact previous shape: no carry, no scan, no copy.
    init?(_ redaction: CredentialRedaction) {
        guard !redaction.isEmpty else { return nil }
        patterns = redaction.patterns
        longest = redaction.longest
        var opens = [Bool](repeating: false, count: 256)
        for pattern in redaction.patterns { opens[Int(pattern[0])] = true }
        self.opens = opens
    }

    /// Bytes off the descriptor, in; publishable bytes out.
    ///
    /// The answer can be empty — a delivery shorter than the pattern is held
    /// back whole — and that is a publication delay rather than a loss. The
    /// ring counts what ARRIVED separately, so nothing about the byte account
    /// depends on when a byte becomes publishable.
    func consume(_ bytes: Data) -> Data {
        carry.append(contentsOf: bytes)
        return replaced(holdingBack: longest - 1)
    }

    /// The channel is over: publish the carry, matching whatever still fits in
    /// it. A pattern cannot be completed by bytes that will never arrive, so
    /// there is nothing left to hold back for.
    func flush() -> Data {
        replaced(holdingBack: 0)
    }

    /// Replace every occurrence in the carry up to the point where a match can
    /// still be decided, and take the published bytes off the front.
    ///
    /// **Every occurrence, and the scan resumes at the REPLACEMENT's own end.**
    /// Clause 7 is written in the singular — "an exact occurrence" — and a
    /// build can read it as one replacement: a single `range(of:)` and one
    /// substitution leaves the rest of the copies exactly where they were and
    /// looks correct in every test that emits the value once. Resuming past a
    /// match rather than at its end is the same fault one step further in: it
    /// steps over an occurrence sitting immediately behind the one just
    /// replaced.
    private func replaced(holdingBack held: Int) -> Data {
        // Past this point a pattern could still be completed by bytes that have
        // not arrived, so no answer here can be final.
        let decidable = max(0, carry.count - held)
        var published: [UInt8] = []
        published.reserveCapacity(carry.count)
        var index = 0
        var literalStart = 0
        while index < decidable {
            guard opens[Int(carry[index])], let length = matchLength(at: index) else {
                index += 1
                continue
            }
            published.append(contentsOf: carry[literalStart..<index])
            published.append(contentsOf: CredentialRedaction.marker)
            count += 1
            index += length
            literalStart = index
        }
        published.append(contentsOf: carry[literalStart..<index])
        carry.removeFirst(index)
        return Data(published)
    }

    /// The length of the longest pattern occurring at `index`, or `nil`.
    private func matchLength(at index: Int) -> Int? {
        for pattern in patterns where index + pattern.count <= carry.count {
            var offset = 0
            while offset < pattern.count, carry[index + offset] == pattern[offset] {
                offset += 1
            }
            if offset == pattern.count { return pattern.count }
        }
        return nil
    }
}
