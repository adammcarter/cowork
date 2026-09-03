import Foundation

// The staging every redaction journey shares: a station whose CLI row declares
// a credential, a worker that echoes what cowork put in its environment, and
// the vocabulary this RED set fixes for the fact of redaction.
//
// Its own file rather than lines inside `JourneyStage`, on the rule the loop
// already keeps: the shared harness files belong to nobody, and a slice that
// edits one makes every other slice's journeys depend on its timing.
//
// EVERY VALUE HERE IS FAKE. Nothing in this file is a credential for anything,
// and none of these workers is a command: they are `printf`, `dd`, `tr` and
// `sleep`. The canary is asserted before and after regardless.

// MARK: The values this slice plants

/// The sentinels, and the two conventions that keep them sharp.
///
/// **No two sentinels that share a station share a prefix.** The assertions
/// below look for RUNS of a secret rather than the whole of it — a marker that
/// carried `sk-r…` would satisfy "the value is absent" and disclose the value's
/// head — and a run check is only meaningful if a hit cannot have come from the
/// sentinel next to it. `sk-red-…` and `zj-blu-…` share nothing.
///
/// **Every sentinel that must be redacted is at least twenty bytes, and the one
/// that must NOT be is three.** ADR 006 clause 8 says a substring too short to
/// redact safely is outside the claim, and does not say where the floor is.
/// This slice deliberately does not pin the number: it pins that three bytes is
/// below any defensible floor and twenty is above it, so any build choosing a
/// floor anywhere in between passes both arms. A row that fixed the floor at
/// eight would be a row about an arbitrary constant.
enum RedactedCredential {
    /// The reference a station's CLI row names. No machine sets it.
    static let reference = "COWORK_RED_OUTPUT_TOKEN"
    /// Where the CLI row asks for it to be placed.
    static let destination = "ECHO_TOKEN"
    /// A second reference, for the station that declares two rows at once.
    static let shortReference = "COWORK_RED_OUTPUT_SHORT"
    /// And its destination.
    static let shortDestination = "TINY_TOKEN"

    /// The ordinary CLI sentinel.
    static let cli = "sk-red-CLI-VALUE-006a"
    /// The endpoint sentinel, for the provider path.
    static let endpoint = "qp-red-ENDPOINT-VALUE-006b"
    /// The one staged to straddle the transcript's 2000-byte cut. Twenty-six
    /// bytes, and the filler around it is sized against that number.
    static let boundary = "vn-red-BOUNDARY-VALUE-006c"
    /// Mirrored while the worker is still running.
    static let live = "hd-red-LIVE-VALUE-006d"
    /// Emitted in two pieces with a pause between them.
    static let split = "tz-red-SPLIT-VALUE-006e"
    /// The one staged to straddle the RING's bound rather than the transcript's
    /// — the boundary that exists before the freeze, not after it.
    static let evicted = "mf-red-EVICTED-VALUE-006g"
    /// A second value, of a DIFFERENT length, for the row that compares two
    /// redactions against each other.
    static let second = "cw-red-SECOND-VALUE-RATHER-LONGER-006f"
    /// A string that looks exactly like a key and that cowork never resolved.
    /// It shares no prefix with any sentinel above, so a run check for one
    /// cannot be answered by the other.
    static let lookalike = "zj-blu-LOOKALIKE-NEVER-RESOLVED-006x"
    /// Three bytes. Below any floor a build could defend, and a substring of
    /// ordinary English — which is the whole point.
    static let tooShort = "abc"

    /// Ordinary prose that is dense in `tooShort`. It must come back byte for
    /// byte: a build that used a three-byte value as a pattern would eat it.
    static let proseFullOfTheShortValue =
        "the abacus, the abbey and the abc of fabric: abcabcabc, and back again"

    static let head = "REDACTION-BEFORE"
    static let tail = "REDACTION-AFTER"

    /// What a worker emits around a value, and what the journeys look for to
    /// know the worker ran and its bytes were retained.
    ///
    /// The markers are the anti-vacuity guard for every row here. A build that
    /// "redacted" by dropping the transcript, failing the dispatch, or serving
    /// an empty page would satisfy "the secret is absent" perfectly.
    static func surrounded(_ value: String) -> String { "\(head)-\(value)-\(tail)" }

    /// The shortest run of a secret that may not survive anywhere.
    ///
    /// Six rather than the whole value, because "the value is absent" is
    /// satisfied by a marker reading `[redacted sk-red-CLI…]`, and clause 7
    /// forbids logging the value in order to prove redaction. Six bytes of a
    /// twenty-plus-byte sentinel cannot arrive by coincidence in a station this
    /// slice wrote every byte of.
    static let shortestRun = 6
}

/// The words a caller reads the FACT of redaction by.
///
/// **These spellings are RED's**, chosen in this repository's own grammar:
/// `status` already renders `output: complete`, `output-dropped-bytes: N` and
/// `output-not-text: …`, so `output-redactions: N` is the same family; a page
/// already renders `bytes-read`, `bytes-retained` and `bytes-evicted`, so
/// `redactions` is the same family there. Clause 7 requires that cowork
/// "records that redaction occurred" and does not spell how, so somebody had to
/// choose, and choosing at RED is what lets the row fail on something.
///
/// **`replaced` is not this flag and may not be made into one.** It is ADR 020
/// clause 9's UTF-8 replacement accounting, it already ships, and it answers a
/// different question — whether bytes had to be mangled to render them as text.
/// A build that overloaded it would leave a caller unable to tell a credential
/// that was removed from a byte that was not text.
enum RedactionFact {
    /// The line `status`, `wait` and `cancel` carry.
    static let statusKey = "output-redactions"
    /// The field an `output` page carries, in BOTH views: the bytes served are
    /// redacted in both, so a caller reading either is owed the same fact.
    static let pageKey = "redactions"
    /// The field that is NOT this one.
    static let notThisKey = "replaced"
}

// MARK: A station whose worker is handed a credential

extension JourneyStage {
    /// A CLI row that declares a credential, and a worker script to run.
    ///
    /// `credential` and `credential_env` travel together because `Dispatcher`
    /// refuses a half-declared pair outright — a station missing one would fail
    /// every row here for a reason about configuration.
    func creditedBackend(_ name: String, running script: String,
                         reference: String = RedactedCredential.reference,
                         destination: String = RedactedCredential.destination) -> String {
        """
        [cli.\(name)]
        executable = "/bin/sh"
        args = ["\(script)", "{task}"]
        task_delivery = "argv"
        credential = "env:\(reference)"
        credential_env = "\(destination)"

        """
    }

    /// One station, one credited row, and the value in the launch environment.
    ///
    /// The value is put in the environment the CLIENT starts cowork with, so
    /// cowork resolves it exactly as it would on a user's machine, rather than
    /// being handed a value by a test seam that does not ship.
    func creditedStation(_ name: String, worker body: String,
                         secret: String, extraRows: String = "") throws -> [String: String] {
        let script = try script(name, body)
        var environment = try configured(
            creditedBackend(name, running: script) + extraRows)
        environment[RedactedCredential.reference] = secret
        return environment
    }

    /// A `[retention]` table naming a SMALL live ring, so the ring's own bound
    /// can be reached with a few kilobytes rather than a megabyte.
    ///
    /// A configured bound and not a test seam: `live_bytes_per_source` is a
    /// shipped configuration key, read at `Configuration.swift:501`, and
    /// `RetentionIsAdmittedBeforeTheWorkerStartsJourney` already drives cowork
    /// through it. The behaviour under test is what happens at the EDGE of that
    /// ring, and the edge is the same edge wherever it is put.
    func ringBoundedTo(_ bytes: Int) -> String {
        """
        [retention]
        live_bytes_per_source = \(bytes)
        live_bytes_total = \(bytes * 64)
        sealed_bytes_total = 67108864

        """
    }

    /// One station holding TWO credited rows: one whose value is long enough to
    /// be a pattern, and one whose value is three bytes.
    ///
    /// Two rows in ONE station and one session on purpose. A suite that proved
    /// only "three bytes is not a pattern" would pass on today's build, which
    /// redacts nothing at all; the long row beside it is what makes the claim
    /// fail for the right reason now and go on meaning something later.
    func twoCreditedStations(long: (name: String, worker: String, secret: String),
                             short: (name: String, worker: String, secret: String))
        throws -> [String: String]
    {
        let longScript = try script(long.name, long.worker)
        let shortScript = try script(short.name, short.worker)
        var environment = try configured(
            creditedBackend(long.name, running: longScript)
            + creditedBackend(short.name, running: shortScript,
                              reference: RedactedCredential.shortReference,
                              destination: RedactedCredential.shortDestination))
        environment[RedactedCredential.reference] = long.secret
        environment[RedactedCredential.shortReference] = short.secret
        return environment
    }
}

// MARK: Workers

/// The workers this slice runs. Each one is `printf`, `dd`, `tr` and `sleep`,
/// and each is written here rather than inline so the bytes a row reasons about
/// and the bytes a worker emits are one text.
enum RedactionWorker {
    /// Emit the credential once, surrounded by the markers, on one channel.
    ///
    /// No trailing newline, deliberately: the byte-accounting row asserts an
    /// EXACT count, and a newline nobody wrote down would make that assertion
    /// about the fixture.
    static func echoing(on channel: String) -> String {
        let redirect = channel == "stderr" ? " >&2" : ""
        return "printf '%s-%s-%s' '\(RedactedCredential.head)' \"$\(RedactedCredential.destination)\" '\(RedactedCredential.tail)'\(redirect)\n"
    }

    /// The same, and then a long sleep — a worker that is still running while
    /// the journey looks at the live mirror or cancels it.
    static func echoingThenWaiting(on channel: String = "stdout",
                                   seconds: Int = 8) -> String {
        echoing(on: channel) + "sleep \(seconds)\n"
    }

    /// Emit the credential in TWO pieces with a pause between them, so no
    /// single 5ms mirror flush ever carries the whole of it.
    ///
    /// The halves are written into the script rather than cut out of
    /// `$ECHO_TOKEN` at run time, because the split point has to be exact and a
    /// `cut` pipeline would put the boundary wherever the pipe buffer happened
    /// to land. The bytes are the same bytes: the station still declares the
    /// reference, cowork still resolves it, and what reaches the ring is
    /// byte-for-byte the value cowork resolved.
    static func splitting(_ secret: String, at point: Int, pausing seconds: String = "0.4")
        -> String
    {
        let first = String(secret.prefix(point))
        let rest = String(secret.dropFirst(point))
        return """
        printf '%s-' '\(RedactedCredential.head)'
        sleep 0.3
        printf '%s' '\(first)'
        sleep \(seconds)
        printf '%s' '\(rest)'
        printf '%s%s' '-' '\(RedactedCredential.tail)'
        sleep 8

        """
    }

    /// Emit far more than the transcript's budget, with the credential placed so
    /// that the 2000-byte cut falls INSIDE it.
    ///
    /// ```
    ///   HEAD MARKER   21 bytes   dropped by the cut
    ///   filler      3000 bytes   dropped by the cut
    ///   the secret    26 bytes   the cut falls 13 bytes into it
    ///   filler      1966 bytes   kept
    ///   TAIL MARKER   21 bytes   kept
    /// ```
    ///
    /// 5034 bytes in total, so the retained tail begins at offset 3034 — which
    /// is inside `[3021, 3047)`, where the secret sits. The two markers are the
    /// proof that the cut landed there and not somewhere else: the head must be
    /// gone and the tail must be present, and only a cut between them does both.
    static func straddlingTheTranscriptCut() -> String {
        """
        printf '%s' 'REDACTION-HEAD-MARKER'
        dd if=/dev/zero bs=1 count=3000 2>/dev/null | tr '\\000' 'H'
        printf '%s' "$\(RedactedCredential.destination)"
        dd if=/dev/zero bs=1 count=1966 2>/dev/null | tr '\\000' 'T'
        printf '%s' 'REDACTION-TAIL-MARKER'

        """
    }

    /// Emit the credential THREE times, two of them touching.
    ///
    /// Clause 7 says "an exact occurrence", singular, and a build can read that
    /// as "the first one" — `range(of:)` followed by one replacement does
    /// exactly that, and the transcript then carries two copies of the value
    /// with the first one tidily removed. The adjacent pair is the second half
    /// of the same question: a scan that restarts past a match it has just
    /// replaced, rather than at the replacement's own end, walks over the
    /// occurrence sitting immediately behind it.
    static func echoingThreeTimes() -> String {
        let value = "$\(RedactedCredential.destination)"
        return "printf '%s-%s%s-MIDDLE-%s-%s' '\(RedactedCredential.head)' \"\(value)\" \"\(value)\" \"\(value)\" '\(RedactedCredential.tail)'\n"
    }

    /// Emit more than the RING holds, with the credential placed so that the
    /// ring's retained window begins INSIDE it.
    ///
    /// Against a ring bounded to `capacity`:
    ///
    /// ```
    ///   REDACTION-HEAD-MARKER      21 bytes   overwritten in the ring
    ///   filler                   1000 bytes   overwritten in the ring
    ///   the credential             L bytes    THE WINDOW BEGINS INSIDE IT
    ///   filler        capacity - 13 - 21 b    kept
    ///   REDACTION-TAIL-MARKER      21 bytes   kept
    /// ```
    ///
    /// The tail after the value is `capacity - 13` bytes, so the oldest byte the
    /// ring still holds sits thirteen bytes into the value. This boundary is
    /// BEFORE the freeze rather than after it, which is what makes it a
    /// different row from the transcript cut.
    static func straddlingTheRingBound(capacity: Int) -> String {
        """
        printf '%s' 'REDACTION-HEAD-MARKER'
        dd if=/dev/zero bs=1000 count=1 2>/dev/null | tr '\\000' 'H'
        printf '%s' "$\(RedactedCredential.destination)"
        dd if=/dev/zero bs=\(capacity - 13 - 21) count=1 2>/dev/null | tr '\\000' 'T'
        printf '%s' 'REDACTION-TAIL-MARKER'

        """
    }

    /// Emit a value cowork resolved AND a look-alike it never did, in one line.
    static func echoingBesideALookalike() -> String {
        "printf '%s-%s-MIDDLE-%s-%s' '\(RedactedCredential.head)' \"$\(RedactedCredential.destination)\" '\(RedactedCredential.lookalike)' '\(RedactedCredential.tail)'\n"
    }

    /// Ordinary prose, and nothing else. For the row that asks what a
    /// three-byte value would cost.
    static func speakingOrdinaryProse() -> String {
        "printf '%s-%s-%s' '\(RedactedCredential.head)' '\(RedactedCredential.proseFullOfTheShortValue)' '\(RedactedCredential.tail)'\n"
    }

    /// Says nothing that could ever match a credential. For the arm that asks
    /// whether a build claims a redaction it did not perform.
    static func sayingNothingSecret() -> String {
        "printf '%s-nothing-here-%s' '\(RedactedCredential.head)' '\(RedactedCredential.tail)'\n"
    }
}

// MARK: Looking for what must not be there

/// The longest run of `secret` this text carries, at least `atLeast` bytes long
/// — or `nil` when it carries none.
///
/// A RUN rather than the whole value, and the LONGEST run rather than the first,
/// because the failure message is the only thing that tells a reader whether a
/// build leaked the value or leaked a marker that quotes its head. Windows are
/// walked longest-first so the answer is the worst thing present.
func longestRun(of secret: String, in text: String,
                atLeast: Int = RedactedCredential.shortestRun) -> String? {
    let characters = Array(secret)
    guard characters.count >= atLeast else { return nil }
    var length = characters.count
    while length >= atLeast {
        for start in 0...(characters.count - length) {
            let window = String(characters[start..<(start + length)])
            if text.contains(window) { return window }
        }
        length -= 1
    }
    return nil
}

/// The same question of raw bytes, for the surfaces that are files rather than
/// renderings — a sealed generation, a live mirror.
func longestRun(of secret: String, in bytes: Data,
                atLeast: Int = RedactedCredential.shortestRun) -> String? {
    longestRun(of: secret, in: String(decoding: bytes, as: UTF8.self), atLeast: atLeast)
}

/// A bounded, readable window around the first place a run appears, for a
/// failure message that says WHERE rather than only THAT.
func around(_ run: String, in text: String, padding: Int = 60) -> String {
    guard let found = text.range(of: run) else { return "" }
    let start = text.index(found.lowerBound,
                           offsetBy: -padding,
                           limitedBy: text.startIndex) ?? text.startIndex
    let end = text.index(found.upperBound, offsetBy: padding,
                         limitedBy: text.endIndex) ?? text.endIndex
    return "…" + String(text[start..<end]) + "…"
}

// MARK: Reading the surfaces

// `spokenOnStderr` used to live here, reading to the END of the string. It now
// lives beside `spokenOnStdout` in `JourneyStage.swift`, and stops at the next
// block cowork opened. Both changes are one correction: `--- standing ---`
// renders BELOW the two channels now, so a reader that ran to the end of a reply
// would hand a caller's own prose back as the worker's stderr.

/// Every banner that ends the region COWORK alone writes, on either surface.
///
/// A status ends in fenced blocks — `--- stdout ---`, `--- stderr ---`,
/// `--- standing ---`, `--- task ---` — and an output page ends in
/// `--- text ---` with the worker's raw bytes under it. Both grammars are here
/// because `field` is asked about both, and a cut that knew only one would leave
/// the other exactly as open.
///
/// `--- liveness ---` is deliberately absent. It is COWORK'S OWN block, rendered
/// below every block a caller supplied, so it is not a boundary of trust — and
/// the first banner from this list already stops a reader above it. `fact` makes
/// the same omission for the same reason, and `livenessBlock` is how that region
/// is read.
private let blocksBelowWhichCoworkIsNotSpeaking = [
    "\n--- standing ---", "\n--- stdout ---", "\n--- stderr ---",
    "\n--- task ---", "\n--- text ---",
]
// MEASURED, dropping `--- text ---` from this list: the journey's page arm
// reddens and its status arm stays green, so each surface's grammar is guarded
// on its own rather than both riding on one assertion.

/// One `key: value` line of a status or an output page, from the region COWORK
/// alone writes.
///
/// `nil` when the key is not there at all, which is a different answer from a
/// key present with a zero — and the redaction-fact row branches on exactly
/// that difference.
///
/// **THE CUT IS WHAT MAKES THE `nil` HONEST, and it was missing.** This reader
/// scanned every line of the whole rendering, worker's bytes and caller's prose
/// included. Position defends the keys cowork DOES state — every field cowork
/// writes renders above every block whose bytes came from somebody else — so the
/// exposure that survived was ABSENCE, which is the half this reader exists to
/// answer. A key cowork chose not to state has no first statement of its own, so
/// the first statement was whoever else wrote one.
///
/// Measured against the built binary at `c1daf6b`, with a worker printing
/// `output-redactions: 4242` and `cursor: FORGED-CURSOR-THE-WORKER-WROTE` onto
/// its own stdout: `field("output-redactions", in: status)` answered `4242` for a
/// dispatch that redacted nothing, and `field("cursor", in: page)` answered the
/// worker's string for a page that was the last one. Neither key was cowork's.
///
/// And that is the dangerous direction rather than a loud one. A test asserting
/// a key is ABSENT fails noisily and gets looked at; a test asserting
/// `field(key) == expected` on a key cowork omits, against a worker printing the
/// expected value, PASSES while proving nothing.
///
/// The same cut `fact` already makes (`SessionWorker.swift`), for the same
/// reason and against the same class. `AKeyCoworkDidNotStateReadsAsAbsentJourney`
/// is the row that keeps it true.
func field(_ key: String, in rendering: String) -> String? {
    let cut = blocksBelowWhichCoworkIsNotSpeaking
        .compactMap { rendering.range(of: $0)?.lowerBound }
        .min()
    let spoken = rendering[rendering.startIndex..<(cut ?? rendering.endIndex)]
    for line in spoken.split(separator: "\n", omittingEmptySubsequences: false)
    where line.hasPrefix("\(key): ") {
        return String(line.dropFirst(key.count + 2))
    }
    return nil
}

/// The bytes an `output` page served under `view: "bytes"`.
func servedBytes(of page: String) -> Data? {
    guard let encoded = field("content", in: page) else { return nil }
    return Data(base64Encoded: encoded)
}

/// The text an `output` page served under `view: "text"`.
func servedText(of page: String) -> String {
    guard let start = page.range(of: "--- text ---\n") else { return "" }
    return String(page[start.upperBound...])
}

// MARK: Driving one dispatch and reading everything it left behind

/// Every cowork-owned boundary one settled CLI dispatch produced.
///
/// Gathered in ONE session, because `output` and `status` are answered by the
/// process that supervised the work — and gathered for every surface at once,
/// because a row about "the credential is nowhere" cannot be honestly split
/// into a row per surface without paying for a dispatch each time.
struct RedactionEvidence {
    let id: String
    let waited: String
    let reported: String
    /// Keyed `"<source>.<view>"`, e.g. `"stdout.text"`.
    let pages: [String: String]
    let recordJSON: String
    let sealed: Data?
    let liveDirectoryRemains: Bool

    /// Every rendering a caller can read, as one list of (what, text) pairs, so
    /// a row asserts over all of them rather than naming four by hand.
    var everyRendering: [(String, String)] {
        var all: [(String, String)] = [("the `wait` rendering", waited),
                                       ("the `status` rendering", reported),
                                       ("record.json on disk", recordJSON)]
        for (name, page) in pages.sorted(by: { $0.key < $1.key }) {
            all.append(("the `output` page \(name)", page))
            if name.hasSuffix(".bytes"), let bytes = servedBytes(of: page) {
                all.append(("the base64 payload of the `output` page \(name)",
                            String(decoding: bytes, as: UTF8.self)))
            }
        }
        if let sealed {
            all.append(("the sealed generation on disk",
                        String(decoding: sealed, as: UTF8.self)))
        }
        return all
    }
}

/// The four `output` calls one dispatch is read by, in the order they are made.
private let readBack = [(id: 4, source: "stdout", view: "text"),
                        (id: 5, source: "stdout", view: "bytes"),
                        (id: 6, source: "stderr", view: "text"),
                        (id: 7, source: "stderr", view: "bytes")]

/// One dispatch, run to its own ending, with every boundary read back.
func redactionEvidence(backend: String, task: String,
                       in environment: [String: String],
                       waitingSeconds: Int = 30) throws -> RedactionEvidence {
    var steps: [([Int: [String: Any]]) -> Message] = [
        { _ in .initialize },
        { _ in .initialized },
        { _ in .call(id: 2, "dispatch_start",
                     ["intent": "a journey dispatch", "task": task, "backend": backend, "workspace": NSNull()]) },
        { replies in .call(id: 3, "dispatch_wait", ["id": minted(replies, at: 2),
                                           "timeout_seconds": waitingSeconds]) },
    ]
    for call in readBack {
        steps.append { replies in
            .call(id: call.id, "dispatch_output", ["id": minted(replies, at: 2),
                                          "source": call.source, "view": call.view])
        }
    }
    steps.append { replies in .call(id: 8, "dispatch_status", ["id": minted(replies, at: 2)]) }

    let replies = try converse(steps, environment: environment)
    let identifier = minted(replies, at: 2)
    let records = URL(fileURLWithPath: environment["COWORK_RECORDS"] ?? "")
    let home = records.appendingPathComponent(identifier)
    var pages: [String: String] = [:]
    for call in readBack {
        pages["\(call.source).\(call.view)"] = replies[call.id]?.text ?? ""
    }
    return RedactionEvidence(
        id: identifier,
        waited: replies[3]?.text ?? "",
        reported: replies[8]?.text ?? "",
        pages: pages,
        recordJSON: (try? String(contentsOf: home.appendingPathComponent("record.json"),
                                 encoding: .utf8)) ?? "",
        sealed: sealedGeneration(under: home),
        liveDirectoryRemains: FileManager.default.fileExists(
            atPath: home.appendingPathComponent("live").path))
}

/// The one sealed generation file a settled dispatch left on disk.
func sealedGeneration(under home: URL) -> Data? {
    let directory = home.appendingPathComponent("output")
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path),
          let name = names.first(where: { !$0.hasPrefix(".") }) else { return nil }
    return try? Data(contentsOf: directory.appendingPathComponent(name))
}

// MARK: Driving a dispatch that is still running

/// Dispatch, look at the running dispatch's own directory, then cancel and wait.
///
/// The inspection happens between two calls of ONE session, which is the only
/// window in which the live mirror exists at all: it is removed at seal, so a
/// journey that looked afterwards would find nothing and could not tell a
/// mirror that was redacted from a mirror that was deleted.
@discardableResult
func whileTheWorkerRuns(
    backend: String, task: String, in environment: [String: String],
    inspect: @escaping (_ id: String, _ records: URL) -> Void
) throws -> [Int: [String: Any]] {
    let records = URL(fileURLWithPath: environment["COWORK_RECORDS"] ?? "")
    return try converse([
        { _ in .initialize },
        { _ in .initialized },
        { _ in .call(id: 2, "dispatch_start",
                     ["intent": "a journey dispatch", "task": task, "backend": backend, "workspace": NSNull()]) },
        { replies in
            inspect(minted(replies, at: 2), records)
            return .call(id: 3, "dispatch_cancel", ["id": minted(replies, at: 2)])
        },
        { replies in .call(id: 4, "dispatch_wait", ["id": minted(replies, at: 2),
                                           "timeout_seconds": 30]) },
    ], environment: environment)
}

/// A live mirror file for one channel of one dispatch.
func liveMirrorFile(_ name: String, of id: String, under records: URL) -> URL {
    records.appendingPathComponent(id).appendingPathComponent("live")
        .appendingPathComponent(name)
}

/// Whether cowork's mirror has PUBLISHED for this dispatch yet, waited for on
/// the filesystem rather than in the reply.
///
/// **The signal has to be one no caller can write, which is why it is a file and
/// not a line.** A journey that asks "has cowork published a liveness block?" by
/// reading the reply cannot answer it on a dispatch whose caller supplied a
/// forged `--- liveness ---` — telling cowork's block from the caller's is the
/// very thing such a journey is there to measure, so using the reply as the
/// gate would make the test assume its own conclusion. `live/<channel>.account`
/// is written by `LiveMirror.publish` under cowork's own records and is
/// therefore outside anything a caller can reach.
///
/// **The window is real and it is small.** Measured on this machine three times
/// against the built binary at `c1daf6b`, from the dispatch directory appearing
/// to the first account file appearing: 49.7 ms, 44.0 ms, 46.0 ms. `dispatch`
/// answers while the work runs, by design, so a `status` sent immediately after
/// it lands inside that window or outside it depending on nothing but how loaded
/// the machine is. `Status.swift` renders liveness only when
/// `MirrorLiveness.liveness(of:)` finds an account to read, and it finds none in
/// there — so cowork writes no fence, the caller's forged one is the last one,
/// and a reader taking the last fence takes the caller's.
///
/// `false` means the mirror never published inside the bound, which is a fact
/// about THIS MACHINE and never about the build. A caller of this helper says so
/// in its failure message.
func waitForMirrorPublication(of id: String, under records: URL,
                              within seconds: TimeInterval = 15) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    let accounts = ["stdout.account", "stderr.account"]
        .map { liveMirrorFile($0, of: id, under: records) }
    while Date() < deadline {
        if accounts.contains(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            return true
        }
        usleep(2_000)
    }
    return false
}

/// Every distinct state a live file passed through while it was being written.
///
/// SAMPLED rather than read once at the end, because a credential that appeared
/// in the mirror for one flush and was overwritten later would still have been
/// on disk, readable by anything on the machine, for as long as it was there.
/// The row is about what the file ever held.
func sampledWhileWriting(_ file: URL, forSeconds seconds: TimeInterval = 3,
                         everyMicroseconds interval: UInt32 = 5_000) -> [Data] {
    var seen: [Data] = []
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if let data = try? Data(contentsOf: file), seen.last != data {
            seen.append(data)
        }
        usleep(interval)
    }
    return seen
}

/// One field of a live mirror's account file, once it says what was asked for.
func liveAccountField(_ key: String, of file: URL,
                      untilItSays wanted: String? = nil,
                      forSeconds seconds: TimeInterval = 3) -> String? {
    var last: String?
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if let text = try? String(contentsOf: file, encoding: .utf8) {
            last = field(key, in: text)
            if wanted == nil || last == wanted { return last }
        }
        usleep(5_000)
    }
    return last
}
