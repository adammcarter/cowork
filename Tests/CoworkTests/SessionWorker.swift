import Foundation

// What the live-session journeys need in one place: the reviewed driver they
// select, the workers that speak it, and how a `key: value` fact is read back
// off any of cowork's surfaces.
//
// Shared rather than copied for the reason `ListedRows` gives — every helper
// here spells out a protocol, and two spellings would be two journeys able to
// disagree about what a turn even is.
//
// ─────────────────────────────────────────────────────────────────────────────
//  THE DRIVER THESE JOURNEYS SELECT — `cowork-session-v1`
// ─────────────────────────────────────────────────────────────────────────────
//
// A driver is ONE REVIEWED UNIT owned by code (the live-session design, v3).
// Configuration selects an identifier and authors nothing: no delimiter, no
// regex, no completion string, no parser template, no success rule. So the
// whole protocol is written down here, in the tests, rather than assembled out
// of configuration values a journey could quietly change.
//
//   identity        cowork-session-v1 — a WIRE PROTOCOL family, not a vendor
//   selected by     [cli.<name>.session] driver = "cowork-session-v1"
//   transport       the worker's stdin, held open for the session's whole life
//   turn 1          delivered as a frame, exactly like every later turn
//   frame           ONE LINE of JSON per turn, LF-terminated:
//                       {"turn":N,"message":"…"}
//                   the message is a JSON string, so LF, CR and every control
//                   survive escaped and no caller text can collide with the
//                   delimiter
//   turn result     the worker APPENDS one line to $COWORK_TURN_PATH, sealed
//                   with the dispatch's own $COWORK_DECLARE_TOKEN:
//                       {"turn":N,"outcome":"succeeded"|"failed","token":"…"}
//                   its own descriptor, because the order stdout and stderr
//                   become readable can never establish where a turn stopped
//   close           cowork closes the worker's stdin; EOF ends the session
//
// `COWORK_TURN_PATH` is the one new child variable these journeys need. It
// lives beside `COWORK_DECLARE_PATH` in the per-dispatch declaration channel,
// so removing the channel removes the turn journal with it.

/// The reviewed driver identifier every journey here selects.
let sessionDriver = "cowork-session-v1"

/// A driver identifier no reviewed registry holds. Deliberately shaped like a
/// plausible one, because the refusal must come from the CLOSED registry and
/// never from a syntax check that a real-looking name would pass.
let unreviewedDriver = "acme-repl-v9"

// MARK: The backends a session is dispatched to

extension JourneyStage {
    /// A backend whose row SELECTS the reviewed driver and authors nothing.
    ///
    /// `task_delivery = "stdin_raw"` and no `{task}` token: the driver owns
    /// initial delivery, so the row names no place to put a task in argv.
    ///
    /// `bounds` are the three measured deadlines, and numbers are the only
    /// thing a session row may carry beyond the identifier. That is the line
    /// the design draws and it is not arbitrary: a bounded number is inert
    /// data, where a delimiter or a completion string is grammar — and grammar
    /// in a file is a file that can define success.
    func interactiveBackend(_ name: String, running script: String,
                            driver: String = sessionDriver,
                            bounds: [String: Int] = [:]) -> String {
        let measured = bounds.keys.sorted()
            .map { "\($0) = \(bounds[$0] ?? 0)\n" }
            .joined()
        return """
        [cli.\(name)]
        executable = "/bin/sh"
        args = ["\(script)"]
        task_delivery = "stdin_raw"

        [cli.\(name).session]
        driver = "\(driver)"
        \(measured)
        """
    }

    /// A row that tries to AUTHOR the protocol rather than select one.
    ///
    /// Every key here is an escape hatch the design forbids by name. The file
    /// must be refused: configuration that can define framing can define
    /// success, and configuration that can define success can lie.
    func framingAuthoredInConfiguration(_ name: String, running script: String,
                                        key: String, value: String) -> String {
        """
        [cli.\(name)]
        executable = "/bin/sh"
        args = ["\(script)"]
        task_delivery = "stdin_raw"

        [cli.\(name).session]
        driver = "\(sessionDriver)"
        \(key) = "\(value)"

        """
    }

    /// A backend with no session row at all — the ordinary one-shot shape, and
    /// the thing `dispatch(interactive: true)` must refuse by name.
    func oneShotBackend(_ name: String, running script: String) -> String {
        """
        [cli.\(name)]
        executable = "/bin/sh"
        args = ["\(script)"]
        task_delivery = "stdin_raw"

        """
    }
}

// MARK: The workers

/// A worker that speaks `cowork-session-v1`: it reads one framed turn per line,
/// echoes the frame it received verbatim on stdout, and declares that turn
/// succeeded.
///
/// Echoing the WHOLE FRAME rather than a parsed message is deliberate. It is
/// the only way a journey can prove a caller's bytes arrived unmerged, unsplit
/// and unescaped without the fixture having to implement a JSON parser in
/// `/bin/sh` — and a fixture that parsed would hide a framing defect behind its
/// own leniency.
let echoingSessionWorker = """
while IFS= read -r frame
do
  printf '%s\\n' "$frame"
  turn=`printf '%s' "$frame" | sed -n 's/^{"turn":\\([0-9][0-9]*\\).*/\\1/p'`
  printf '{"turn":%s,"outcome":"succeeded","token":"%s"}\\n' \\
    "$turn" "$COWORK_DECLARE_TOKEN" >> "$COWORK_TURN_PATH"
done
exit 0
"""

/// The same driver, but the worker reports the SIZE of each frame instead of
/// its content.
///
/// For the frames too big to echo: cowork retains a bounded tail of what a
/// worker says, so a journey asserting on a two-hundred-kilobyte echo would be
/// measuring output retention rather than framing. A count survives the bound.
let measuringSessionWorker = """
while IFS= read -r frame
do
  printf 'frame-bytes=%s\\n' `printf '%s' "$frame" | wc -c | tr -d ' '`
  turn=`printf '%s' "$frame" | sed -n 's/^{"turn":\\([0-9][0-9]*\\).*/\\1/p'`
  printf '{"turn":%s,"outcome":"succeeded","token":"%s"}\\n' \\
    "$turn" "$COWORK_DECLARE_TOKEN" >> "$COWORK_TURN_PATH"
done
exit 0
"""

/// The same, but the turn it declares FAILED. ADR 018 clause 2: a failed turn
/// ends the dispatch rather than returning it to the caller.
let failingSessionWorker = """
IFS= read -r frame
printf '%s\\n' "$frame"
turn=`printf '%s' "$frame" | sed -n 's/^{"turn":\\([0-9][0-9]*\\).*/\\1/p'`
printf '{"turn":%s,"outcome":"failed","token":"%s"}\\n' \\
  "$turn" "$COWORK_DECLARE_TOKEN" >> "$COWORK_TURN_PATH"
while true; do sleep 1; done
"""

/// A worker that finishes turn 1 honestly and then SHUTS ITS OWN STDIN while
/// staying alive.
///
/// The clean fixture for a standalone input-delivery fault, and the reason it
/// has to close rather than exit: a worker that exited would let the reaper
/// claim the ending first, and the mapping being tested is the one where
/// nothing about the WORKER went wrong at all — only the channel to it.
let deafSessionWorker = """
IFS= read -r frame
printf '%s\\n' "$frame"
turn=`printf '%s' "$frame" | sed -n 's/^{"turn":\\([0-9][0-9]*\\).*/\\1/p'`
printf '{"turn":%s,"outcome":"succeeded","token":"%s"}\\n' \\
  "$turn" "$COWORK_DECLARE_TOKEN" >> "$COWORK_TURN_PATH"
exec 0<&-
while true; do sleep 1; done
"""

/// A worker that takes turn 1 honestly, declares it, and then STOPS READING
/// while holding its input open.
///
/// The fixture the review found, and it is worth the paragraph. A pipe holds
/// 64 KiB; a reply larger than that cannot fit, and the worker is not draining
/// it — so the transfer is **guaranteed** blocked in the kernel rather than
/// probably blocked after a sleep. Three separate obligations fall out of one
/// deterministic fact:
///
///   * `reply` must still RETURN, because the harness cannot send the next
///     request until it does. A writer sitting on the station's ordering point
///     would never let it, and the per-request deadline would fire instead.
///   * `cancel` must still be admitted while that write is stuck.
///   * the per-turn bound must expire in the `input_delivery` phase.
///
/// It records its own process group so a journey that deliberately kills its
/// cowork can clean up after itself; nothing here may leave a blocked `sh`
/// behind.
func stubbornSessionWorker(recording pids: String) -> String {
    """
    printf '%s\\n' "$$" > '\(pids)'
    IFS= read -r frame
    printf '%s\\n' "$frame"
    turn=`printf '%s' "$frame" | sed -n 's/^{"turn":\\([0-9][0-9]*\\).*/\\1/p'`
    printf '{"turn":%s,"outcome":"succeeded","token":"%s"}\\n' \\
      "$turn" "$COWORK_DECLARE_TOKEN" >> "$COWORK_TURN_PATH"
    sleep 300 &
    printf '%s\\n' "$!" >> '\(pids)'
    wait
    """
}

/// A worker whose FIRST act is to create a file in the stage.
///
/// `list` coming back empty proves no record was written; it does not prove no
/// worker was started. A build that spawned, watched the handshake fail and
/// then refused would pass that and still have run the user's backend. The
/// sentinel is what tells those apart — the same job the canary does for the
/// task text, one layer in.
func sentinelPlantingWorker(_ sentinel: String) -> String {
    """
    printf 'started\\n' > '\(sentinel)'
    exit 0
    """
}

/// A worker that takes its turn and never declares anything. What the per-turn
/// bound exists for: the phase it expires in is `worker_execution`, and saying
/// so is what stops the record reading as though delivery were the problem.
let silentSessionWorker = """
IFS= read -r frame
printf 'SESSION JOURNEY: working\\n'
while true; do sleep 1; done
"""

/// A worker that declares a TERMINAL stop mid-session. `needs_input` and
/// `blocked` never become aliases for `awaiting_input`: one says the worker is
/// gone, the other says it is still there, and that is the whole feature.
func terminallyDeclaringSessionWorker(_ stop: String, reason: String,
                                      question: String? = nil) -> String {
    // The statement is built inside a SINGLE-QUOTED `printf` format, so an
    // apostrophe in a reason or a question closes the quote and the script the
    // stage writes is not a script at all — `sh` reports "unexpected EOF while
    // looking for matching `''" and the worker dies before it declares
    // anything. Silently, from the test's point of view: what comes back is an
    // ordinary `failed` with an exit code, which reads exactly like a build that
    // never carried the declaration.
    //
    // Every value goes through the shell's own escape, so a reason with no
    // apostrophe emits the byte-identical script it always did, and one with an
    // apostrophe now arrives whole instead of taking the worker down.
    let asked = question.map { #","question":"\#(shellQuoted($0))""# } ?? ""
    return """
    IFS= read -r frame
    printf '%s\\n' "$frame"
    printf '{"stop":"\(stop)","reason":"\(shellQuoted(reason))"\(asked),"token":"%s"}' \\
      "$COWORK_DECLARE_TOKEN" > "$COWORK_DECLARE_PATH"
    while true; do sleep 1; done
    """
}

/// One value, safe to sit inside a single-quoted shell word.
///
/// The only character a single-quoted word cannot hold is the apostrophe, and
/// the only way to carry one is to leave the quotes, escape it, and go back in.
/// Everything else — including the backslash — passes through untouched, which
/// keeps the `printf` FORMAT's own escape processing exactly as it was.
func shellQuoted(_ text: String) -> String {
    text.replacingOccurrences(of: "'", with: #"'\''"#)
}

/// The one-shot worker whose contract the spike found: it SLURPS its whole
/// stdin and cannot start until EOF. Holding the pipe open for it would hang it
/// for ever, which is why stdin lifetime belongs to the driver and not to a
/// blanket generalisation.
func slurpingOneShotWorker(writingTo file: String) -> String {
    """
    cat > "\(file)"
    printf 'SESSION JOURNEY: slurped\\n'
    exit 0
    """
}

// MARK: Driving a session

/// One live session, ended the way a client ends one: EOF, and then patience.
///
/// `drain` rather than `converse` on purpose, and it is a safety rule rather
/// than a stylistic one. An interactive worker WAITS — that is what makes it
/// interactive — so a journey that terminated the server instead would leave a
/// blocked `sh` behind for every test in the file. Cowork's departure claims an
/// ending for each worker it is holding and then stops it, so leaving through
/// the front door is what reaps them.
func liveSession(_ steps: [([Int: [String: Any]]) -> Message],
                 environment: [String: String]) throws -> [Int: [String: Any]] {
    try drain(steps, environment: environment).replies
}

/// The identifier a `dispatch` or `follow_up` reply carried, or an empty string
/// — which names no dispatch and is refused, so a broken step fails on the
/// assertion rather than silently addressing something else.
///
/// **It reads a FIELD now, and used to read the whole reply.** Line one of every
/// carrier belongs to the directive, so a mint reply is no longer a bare
/// identifier — it states the directive, then `id:`, then the dispatch the
/// directive is about. This is a harness reader catching up with the wire, not
/// an assertion changing its mind: the contract itself is asserted, loudly and
/// on its own, in `ALiveDispatchSaysWhichCallAdvancesItJourney`.
func dispatched(_ replies: [Int: [String: Any]], at id: Int) -> String {
    identifier(replies[id])
}

/// The identifier ONE reply carried, whichever tool answered it.
///
/// Every carrier states `id:` — a mint reply, a status, a wait — so this reads
/// the same field off all of them, and a journey that reaches for the identifier
/// does not have to know which call produced the reply it is holding.
///
/// An absent field answers with the empty string, which names no dispatch and is
/// refused, so a broken step fails on an assertion rather than silently
/// addressing something else.
func identifier(_ reply: [String: Any]?) -> String {
    guard let text = reply?.text else { return "" }
    return fact("id", in: text) ?? ""
}

/// Open an interactive session and answer with the replies so far.
///
/// The shape every journey below starts from: initialise, dispatch
/// interactively, then read the record back so the awaited turn is a fact a
/// caller was told rather than a number the test assumed.
func openingASession(task: String, backend: String)
    -> [([Int: [String: Any]]) -> Message] {
    [{ _ in .initialize },
     { _ in .initialized },
     { _ in .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": task, "backend": backend,
                                      "workspace": NSNull(), "interactive": true]) },
     { replies in .call(id: 3, "dispatch_status", ["id": dispatched(replies, at: 2)]) }]
}

// MARK: Reading a fact back

/// The part of a rendering COWORK itself wrote.
///
/// The guard `ListedRows.keyed` keeps, for the same reason and a sharper one.
/// Every fixture in these files echoes CALLER-CONTROLLED BYTES back through the
/// worker's stdout, and `status` renders that stdout in the same `key: value`
/// grammar it renders its own facts in — so without a cut, a reply whose text
/// is `state: succeeded` forges a fact, and the forgery is indistinguishable
/// from cowork having said it. `status` puts the worker's bytes last, under
/// labelled banners: everything before the first banner is cowork's.
///
/// A CLOSED KEY SET was the other option and is deliberately not used. It would
/// make `states(_:in:)` answer `false` for every key outside the set — which is
/// exactly the set an overclaim like `delivered:` would come from — so the one
/// assertion that most needs to be able to see a foreign key would silently
/// stop being able to.
///
/// **The residual this note used to carry is GONE, and it was real.** It read:
/// `task:` renders a caller's task verbatim, so a task carrying a newline and a
/// well-formed line could still forge one. Measured on the build before this
/// change, it did — the first `verdict:` a reader took off a default `status`
/// was the CALLER'S, on a dispatch that had failed. `status` no longer states a
/// bare `task:` at all: the default carries a bounded head rendered through the
/// shipped escape grammar, where a newline arrives as a visible `\u{A}` and
/// cannot open a line, and the exact bytes come back only when they are asked
/// for by name and only LAST, behind `--- task ---` — which is one of the
/// banners this cut already stops at.
///
/// What the cut is for is the REPLIES: those come back through stdout, in the
/// same `key: value` grammar, and a worker echoing `state: succeeded` would
/// otherwise be indistinguishable from cowork saying it.
///
/// **`--- standing ---` IS ONE OF THE BANNERS, and it was not always.** Adding
/// it is not tidiness. A caller's standing prose renders VERBATIM and
/// multi-line (`Status.swift:545`), the banner that opens it has no closing
/// banner, and cowork writes more `key: value` lines after it — so every key
/// below that point was a key a caller could state first, and `fact` takes the
/// FIRST statement of a key.
///
/// Measured, driving the built binary with standing prose reading
/// `worker-output: FORGED-BY-THE-CALLER / output-dropped-bytes: 999999 /
/// output-redactions: 4242`:
///
/// ```
///   fact("worker-output")        = FORGED-BY-THE-CALLER      ← the caller's
///   fact("output-dropped-bytes") = 999999                    ← the caller's
///   fact("output-redactions")    = 4242                      ← the caller's
///   fact("state")                = running                   ← cowork's, above
/// ```
///
/// The `output-*` three were reachable this way BEFORE the liveness fence
/// existed; the block only added three more. Cutting here turns every one of
/// them from a forged value a test reads as cowork's into NOTHING, and nothing
/// fails an assertion loudly where a forged value passes one quietly.
///
/// **COWORK NOW WRITES IN TWO REGIONS AND THIS HELPER RETURNS THE FIRST.** The
/// liveness block is cowork's own and sits below every caller-supplied block, on
/// purpose — being last is what makes cowork's fence the authoritative one. It
/// is unreachable from here by design, and `livenessBlock(in:)` is how it is
/// read. A test asserting on liveness through `fact` is reading the wrong region
/// and will get `nil` for its trouble.
///
/// **Internal rather than private, because a journey now asserts on the REGION
/// and not only on a key inside it.** "Cowork never writes a continuation
/// handle down" is a claim about everything cowork authored, so it cannot be
/// made one key at a time — a build that moved the bytes to a key nobody named
/// would satisfy every per-key assertion there is. The cut itself stays in one
/// place: two spellings of "where cowork stops speaking" would be two journeys
/// able to disagree about what they read.
func spokenByCowork(_ text: String) -> Substring {
    // `--- task ---` joins them because a ROLE reply ends with the rendered
    // task, and a rendered task is a caller's own slot values: a value holding
    // a newline can write a well-formed `id:` or `role-digest:` line. The cut
    // moving EARLIER is the point — every reader here takes the first statement
    // of a key, and a forgery below the banner can no longer be one.
    let banners = ["\n--- standing ---", "\n--- stdout ---", "\n--- stderr ---",
                   "\n--- task ---"]
    let cut = banners.compactMap { text.range(of: $0)?.lowerBound }.min()
    return text[text.startIndex..<(cut ?? text.endIndex)]
}

/// The exact task a reply carried, or `nil` if it carried none.
///
/// The INVERSE of the cut above, and it lives here for the reason the cut does:
/// two spellings of "where cowork stops speaking" would be two journeys able to
/// disagree about what they read, and an inverse spelled somewhere else is the
/// same defect facing the other way.
///
/// Everything after the LAST fence, byte for byte and to the end of the reply.
/// The last one, because the task is genuinely last — nothing cowork writes
/// comes after it, which is what leaves a caller's bytes with nothing below them
/// to forge. Taking the first would find a role reply's `--- standing ---`
/// neighbour if one were ever added above it.
///
/// A DEFAULT reply has no fence and answers `nil`, which is the honest answer:
/// the exact text is asked for by name (`detail: "with_full_task"`), and a
/// helper that fell back to the bounded head would let a journey believe it had
/// read exact bytes when it had read 280 escaped characters.
func exactTask(in text: String) -> String? {
    let fence = "\n--- task ---\n"
    guard let range = text.range(of: fence, options: .backwards) else { return nil }
    return String(text[range.upperBound...])
}

/// The fence opening the part of a reply that varies with the CLOCK rather than
/// with the dispatch.
let livenessFence = "--- liveness ---"

/// Everything a reply says that does NOT vary with time — the region two reads
/// of one unchanged dispatch must agree on, byte for byte.
///
/// A BOUNDARY, deliberately, and not a list of key names. A filter naming
/// `worker-output`, `mirror-published-ago` and `mirror` would be correct exactly
/// until a fourth line joined the block, and it would fail silently then: the new
/// key would be compared, the comparison would flake, and the flake would read as
/// a race in whatever was being tested. A fence cannot rot that way, because what
/// is excluded is a REGION and the renderer decides what goes in it.
///
/// **It takes the LAST fence, and that is load-bearing rather than defensive.**
/// `--- standing ---` renders a caller's prose verbatim and multi-line, so a
/// caller who writes `--- liveness ---` into their standing instructions writes a
/// line cowork's own is otherwise indistinguishable from. Cowork writes its fence
/// after every caller-supplied block, so the last one is cowork's — the same
/// reasoning `exactTask` uses for `--- task ---`.
///
/// The exact task is removed FIRST: it is caller bytes under no restriction at
/// all, and a task carrying the fence would otherwise win the last-occurrence
/// contest outright.
///
/// A reply with no liveness block has no fence, and every byte of it is
/// comparable. That is the honest answer rather than a special case.
func timeInvariant(_ text: String) -> String {
    var body = text
    if let task = body.range(of: "\n--- task ---\n", options: .backwards) {
        body = String(body[..<task.lowerBound])
    }
    guard let fence = body.range(of: "\n\(livenessFence)\n", options: .backwards) else {
        return body
    }
    return String(body[..<fence.lowerBound])
}

/// The liveness block's own lines, fence excluded. `nil` when there is none,
/// which is a different answer from an empty block.
func livenessBlock(in text: String) -> [String]? {
    var body = text
    if let task = body.range(of: "\n--- task ---\n", options: .backwards) {
        body = String(body[..<task.lowerBound])
    }
    guard let fence = body.range(of: "\n\(livenessFence)\n", options: .backwards) else {
        return nil
    }
    return String(body[fence.upperBound...])
        .split(separator: "\n", omittingEmptySubsequences: false)
        .map(String.init)
        .filter { !$0.isEmpty }
}

/// The value of one `key: value` line that COWORK stated.
///
/// Exact and case-sensitive, and it matches a WHOLE key: `turn-id` must never
/// be answered by `in-response-to-turn`, and `timeout-limit` must never be
/// answered by a line that merely contains it.
func fact(_ key: String, in text: String) -> String? {
    for line in spokenByCowork(text).split(separator: "\n", omittingEmptySubsequences: false) {
        guard let colon = line.firstIndex(of: ":") else { continue }
        guard line[line.startIndex..<colon] == Substring(key) else { continue }
        var value = String(line[line.index(after: colon)...])
        if value.hasPrefix(" ") { value.removeFirst() }
        return value
    }
    return nil
}

/// Whether any line states this key at all. Distinct from a value being empty,
/// which is a thing a build could legitimately say.
func states(_ key: String, in text: String) -> Bool { fact(key, in: text) != nil }

/// Every line the worker put on stdout, as separate lines, with cowork's own
/// lines around them stripped. A journey asserting on what the worker RECEIVED
/// reads this, never the whole rendering — otherwise a word cowork wrote could
/// pass for a word the worker was handed.
func framesEchoed(_ status: String) -> [String] {
    spokenOnStdout(status)
        .split(separator: "\n", omittingEmptySubsequences: true)
        .map(String.init)
}

/// The words a build must never use to describe an admission.
///
/// `reply` acknowledges ADMISSION, not delivery. Completing the pipe write
/// would still not prove the worker read or parsed anything, so every one of
/// these would be cowork stating something it has not established.
let deliveryOverclaims = ["sent", "delivered", "received", "acknowledged"]

/// Every overclaim the answer makes, as a KEY or in PROSE.
///
/// Obligation 92 says the words are absent, not absent-as-keys. Checking only
/// the keys passes a build whose acknowledgement reads "the message has been
/// sent to the worker" — which is the sentence the whole admission-versus-
/// delivery distinction exists to prevent, in the place a caller actually reads.
func overclaimsMade(in text: String) -> [String] {
    let cowork = String(spokenByCowork(text)).lowercased()
    return deliveryOverclaims.filter { cowork.contains($0) || states($0, in: text) }
}

/// A conspicuous, inert payload. Every reply below carries one, so a fixture
/// that quietly became a command is caught by the canary rather than by the
/// machine it ran on.
func sessionPayload(_ what: String) -> String { "SESSION JOURNEY: \(what)" }
