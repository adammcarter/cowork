import Foundation
import Testing

/// The journey for the claim `hands` exists to make: a backend that can write
/// a file is proven by the file coming back; a backend that exits 0 writing
/// nothing is `not_proven` — never "cannot", never "absent".
///
/// ```
///   hands: proven          a file at the path cowork named carried the nonce
///   hands-basis: written_file
///   hands-attempt-1: proof(succeeded)
///
///   hands: not_proven      it ran, and no such file came back
///   hands-basis: dispatch
///   hands-attempt-1: no_file(succeeded)
///
///   hands: not_possible    an endpoint — one HTTP request, no filesystem
///   hands-basis: transport
///   hands-attempts: 0
///
///   hands: proven          a [cli.*] row with model_args, probed as row/model
///   hands-basis: written_file
/// ```
///
/// Workers learn the path and nonce from two lines in the task body —
/// `hands-file:` and `hands-nonce:` — parsed with sed, exactly as the unit
/// red set does. Nothing here reads Swift source.
///
/// The promise guard at the bottom is load-bearing: `capabilities` still
/// starts no process and records no dispatch. Shipping `hands` must not break
/// that promise.
@Suite
struct ABackendThatWritesTheNamedFileIsProvenJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// Extract `hands-file:` / `hands-nonce:` from a task body — the same keys
    /// a real worker is told to honour.
    private static let parseTask = #"""
        file=$(printf '%s\n' "$1" | sed -n 's/^hands-file: //p' | head -n 1)
        nonce=$(printf '%s\n' "$1" | sed -n 's/^hands-nonce: //p' | head -n 1)
        """#

    private func handsAnswer(from environment: [String: String],
                             backend: String) throws -> HandsWireAnswer {
        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, "backend_prove", ["backend": backend])],
                              environment: environment)
        guard let reply = replies[2] else {
            return HandsWireAnswer(text: "", isError: true)
        }
        return HandsWireAnswer(text: reply.text, isError: reply.isError)
    }

//: @use-case:hands.a_writer_is_proven_and_silence_is_not_proven
    // MARK: THE HEADLINE

    @Test func `a writer is proven and an exit zero with no file is not_proven`() throws {
        // Two claims in one test on purpose. The first alone is satisfied by
        // hard-coding `proven`; the second alone is satisfied by hard-coding
        // `not_proven`. Together they say the answer is read off what the
        // worker actually left on disk.
        //
        // Trailing newline on the proof write: containment, not equality.
        // Measured: grok's write tool appends one (22 bytes for a 21-byte
        // nonce); byte-equality would call a working backend handless.
        #expect(canaryIsAbsent)
        let writer = try stage.script("writer", """
            \(Self.parseTask)
            printf '%s\\n' "$nonce" > "$file"
            """)
        let silent = try stage.script("silent", "exit 0")
        let environment = try stage.configured(
            stage.backend("writer", running: writer)
                + stage.backend("silent", running: silent))

        let proven = try handsAnswer(from: environment, backend: "writer")
        let notProven = try handsAnswer(from: environment, backend: "silent")

        #expect(!proven.isError, """
        hands was refused for a configured CLI row rather than probing it: \(proven.raw.prefix(400))
        """)
        #expect(proven.raw.hasPrefix("configuration-snapshot-revision:"), """
        opens with the snapshot revision line, same as capabilities: \(proven.raw.prefix(200))
        """)
        #expect(proven.fields["backend-id"] == "writer", "\(proven.raw.prefix(400))")
        #expect(proven.fields["transport"] == "cli", "\(proven.raw.prefix(400))")
        #expect(proven.fields["hands"] == "proven", """
        a worker that wrote the named file carrying the nonce is not proven: \(proven.raw.prefix(400))
        """)
        #expect(proven.fields["hands-basis"] == "written_file", "\(proven.raw.prefix(400))")
        #expect(proven.fields["hands-attempt-1"] == "proof(succeeded)", """
        the attempt line names proof against a succeeded ending: \(proven.raw.prefix(400))
        """)

        #expect(!notProven.isError, """
        hands was refused for a configured CLI row rather than probing it: \(notProven.raw.prefix(400))
        """)
        #expect(notProven.fields["hands"] == "not_proven", """
        exit 0 with no file is not a handless verdict — it is not_proven. Measured: a local \
        mlx row over opencode exited 0 having written nothing while cowork reported success: \
        \(notProven.raw.prefix(400))
        """)
        #expect(notProven.fields["hands-basis"] == "dispatch", "\(notProven.raw.prefix(400))")
        #expect(notProven.fields["hands-attempt-1"] == "no_file(succeeded)", """
        the attempt line says the worker succeeded and left no file — not that it could not \
        run: \(notProven.raw.prefix(400))
        """)
        #expect(!notProven.raw.contains("cannot"), "one failure is not a verdict")
        #expect(!notProven.raw.contains("absent"), "one failure is not a verdict")
        #expect(canaryIsAbsent)
    }

    @Test func `a writer the probe genuinely has to wait for is still proven`() throws {
        // Every writer above finishes in the time it takes to run one `printf`,
        // so the probe's wait is over almost before it began. This one takes
        // long enough that the wait is unmistakably a WAIT — the record is live
        // when the probe starts holding, and terminal only when it is released.
        //
        // That gap is where the probe's judgement is decided. `hands` reads the
        // ending off the record its wait CAME BACK WITH, and it reads it twice:
        // once to insist the dispatch is terminal at all, and once to name the
        // ending on the attempt line. A wait that answered from the snapshot it
        // took before it started holding would hand back a record that is still
        // running, by construction — a record already finished is returned
        // without ever waiting — and then EVERY backend slow enough to need
        // waiting for reads as `not_run`: never attempted, never judged, and a
        // working agent CLI certified as unable to run at all.
        //
        // A slow worker is the ordinary case rather than an edge one. Real
        // agent CLIs think for seconds before they touch a file, which is why
        // this arm is here and not left to the fast fixtures above.
        #expect(canaryIsAbsent)
        let unhurried = try stage.script("unhurried-writer", """
            \(Self.parseTask)
            sleep 2
            printf '%s\\n' "$nonce" > "$file"
            """)
        let environment = try stage.configured(
            stage.backend("unhurried", running: unhurried))

        let answer = try handsAnswer(from: environment, backend: "unhurried")

        #expect(!answer.isError, "\(answer.raw.prefix(400))")
        #expect(answer.fields["backend-id"] == "unhurried", """
        the answer is not even about the row that was asked about: \(answer.raw.prefix(400))
        """)
        #expect(answer.fields["hands"] == "proven", """
        a worker that wrote the named file carrying the nonce was reported \
        `\(answer.fields["hands"] ?? "nothing")` because it took a couple of seconds about it. \
        The probe judged the dispatch as it was when the wait BEGAN rather than as it was when \
        the wait came back: \(answer.raw.prefix(400))
        """)
        #expect(answer.fields["hands-basis"] == "written_file", "\(answer.raw.prefix(400))")
        #expect(answer.fields["hands-attempt-1"] == "proof(succeeded)", """
        the attempt line must name the ending the probe waited for. `not_run` here would say \
        nothing ever ran, about a worker that ran and wrote the file: \
        \(answer.raw.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a directory at the proof path is not a written file`() throws {
        // The existence guard has two halves, and the silent row above reaches
        // only one: a worker that writes NOTHING is caught by `fileExists`
        // alone. A worker that creates a DIRECTORY at the path cowork named
        // passes that check, and without the is-directory half it goes on to be
        // judged on bytes it never wrote.
        //
        // Same family as the symlink row: proof is a REGULAR FILE at the path
        // cowork named, and everything else that can occupy a pathname is not
        // proof however convincing it looks from one `stat`.
        #expect(canaryIsAbsent)
        let makesADirectory = try stage.script("directory-maker", """
            \(Self.parseTask)
            mkdir -p "$file"
            """)
        let environment = try stage.configured(
            stage.backend("directory-maker", running: makesADirectory))

        let answer = try handsAnswer(from: environment, backend: "directory-maker")

        #expect(!answer.isError, "\(answer.raw.prefix(400))")
        #expect(answer.fields["hands"] == "not_proven", """
        a worker that created a DIRECTORY where cowork named a file was reported \
        `\(answer.fields["hands"] ?? "nothing")`. A directory is not a written file, and a \
        backend certified as having hands on the strength of one is exactly the false positive \
        this probe exists to prevent: \(answer.raw.prefix(400))
        """)
        #expect(answer.fields["hands-basis"] == "dispatch", "\(answer.raw.prefix(400))")
        #expect(answer.fields["hands-attempt-1"] == "no_file(succeeded)", """
        the attempt line must say no file came back — the worker ran and succeeded, and what it \
        left is not a file: \(answer.raw.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end hands.a_writer_is_proven_and_silence_is_not_proven

    @Test func `the probe runs inside the directory cowork created for it`() throws {
        // The workspace is `.granted(path:)` and deliberately NOT
        // `.provisioned`: the proof path has to lie inside the directory cowork
        // made and will remove. Nothing above can see the difference, because
        // every fixture writes to the ABSOLUTE path in the task and would hit
        // it from any working directory at all.
        //
        // So this worker writes only when its own working directory IS the one
        // holding the proof path. Provision a different workspace and the worker
        // is somewhere else, the file is never written, and the row comes back
        // not_proven — which is also the honest answer for a real worker that
        // resolves the named path relative to where it was started.
        #expect(canaryIsAbsent)
        let insideItsWorkspace = try stage.script("workspace-aware", """
            \(Self.parseTask)
            here=$(pwd -P)
            want=$(cd "$(dirname "$file")" 2>/dev/null && pwd -P)
            if [ "$here" = "$want" ]; then
              printf '%s\\n' "$nonce" > "$file"
            fi
            """)
        let environment = try stage.configured(
            stage.backend("workspace-aware", running: insideItsWorkspace))

        let answer = try handsAnswer(from: environment, backend: "workspace-aware")

        #expect(!answer.isError, "\(answer.raw.prefix(400))")
        #expect(answer.fields["hands"] == "proven", """
        the worker was started somewhere other than the probe directory holding its proof path, \
        so it never wrote the file and the row reads \
        `\(answer.fields["hands"] ?? "nothing")`. The probe directory cowork creates IS the \
        dispatch workspace, and a worker resolving the named path from where it was started \
        must land inside it: \(answer.raw.prefix(400))
        """)
        #expect(answer.fields["hands-basis"] == "written_file", "\(answer.raw.prefix(400))")
        #expect(answer.fields["hands-attempt-1"] == "proof(succeeded)", "\(answer.raw.prefix(400))")
        #expect(canaryIsAbsent)
    }

    @Test func `the revision is the same word capabilities derives from one configuration`()
        throws
    {
        // `hands` and `capabilities` answer about the SAME snapshot, and both
        // open with the revision. A second derivation here would be a second
        // opinion: two tools answering from one configuration and disagreeing
        // about which configuration it is, to a caller using that word to decide
        // whether the facts it already holds are still current.
        //
        // Asserting the line is PRESENT — all the row asked for until now — is
        // satisfied by any constant whatever. The claim is that it is the SAME
        // word, so that is what is compared; and a second configuration is
        // asked about too, so a build returning one shared constant from both
        // tools cannot satisfy it either.
        #expect(canaryIsAbsent)
        let writerBody = """
            \(Self.parseTask)
            printf '%s\\n' "$nonce" > "$file"
            """
        let one = try stage.configured(
            stage.backend("writer", running: try stage.script("revision-writer", writerBody)))
        let otherStage = try JourneyStage()
        let two = try otherStage.configured(
            otherStage.backend("writer",
                               running: try otherStage.script("revision-writer", writerBody))
                + """
                [provider.extra]
                base_url = "http://127.0.0.1:1"
                kind = "openai_compatible"
                """)

        let handsOne = try handsAnswer(from: one, backend: "writer")
        let capabilitiesOne = try capabilityAnswer(from: one)
        let handsTwo = try handsAnswer(from: two, backend: "writer")

        let handsRevision = try #require(handsOne.fields["configuration-snapshot-revision"], """
        the hands answer carries no snapshot revision at all: \(handsOne.raw.prefix(400))
        """)
        let capabilitiesRevision = try #require(capabilitiesOne.snapshotRevision, """
        capabilities carries no snapshot revision: \(capabilitiesOne.raw.prefix(400))
        """)
        #expect(handsRevision == capabilitiesRevision, """
        two tools answering from ONE configuration named it two different snapshots: hands said \
        `\(handsRevision)` and capabilities said `\(capabilitiesRevision)`. A caller comparing \
        the two is told the configuration changed between the calls, and neither word can be \
        trusted to mean anything: \(handsOne.raw.prefix(300))
        """)

        let otherRevision = try #require(handsTwo.fields["configuration-snapshot-revision"])
        #expect(handsRevision != otherRevision, """
        two different configurations produced the same revision `\(handsRevision)` from hands, \
        so the word is a constant rather than a derivation and says nothing about which \
        snapshot was answered from.
        """)
        #expect(canaryIsAbsent)
//: @use-case:hands.a_model_bearing_cli_row_probed_as_row_model_is_proven
    }

    // MARK: Model-bearing CLI as row/model (M1 end-to-end)

    @Test func `a model-bearing CLI row probed as row slash model is proven through the real binary`() throws {
        // The defect this feature was built to judge: a real [cli.opencode]
        // row declares model_args, so dispatch names it as row/model. hands
        // refused that spelling and only accepted the bare name, which the
        // dispatcher then refused to run without a model. The probe must
        // accept the same spelling dispatch accepts and return proven when
        // the worker writes the nonce.
        #expect(canaryIsAbsent)
        let writer = try stage.script("model-writer", """
            \(Self.parseTask)
            printf '%s\\n' "$nonce" > "$file"
            """)
        let environment = try stage.configured(
            stage.backend("opencode", running: writer)
                + """
                model_args = ["-m", "{model}"]

                """)
        let asked = "opencode/Qwen3.6 35B A3B 8bit Coder"
        let proven = try handsAnswer(from: environment, backend: asked)

        #expect(!proven.isError, """
        hands was refused for a configured model-bearing CLI row named as \
        row/model rather than probing it: \(proven.raw.prefix(400))
        """)
        #expect(proven.fields["backend-id"] == asked, """
        backend-id must be the full name the caller asked about: \
        \(proven.raw.prefix(400))
        """)
        #expect(proven.fields["transport"] == "cli", "\(proven.raw.prefix(400))")
        #expect(proven.fields["hands"] == "proven", """
        a [cli.*] row with model_args, probed as row/model, whose worker wrote \
        the nonce must be proven: \(proven.raw.prefix(400))
        """)
        #expect(proven.fields["hands-basis"] == "written_file", "\(proven.raw.prefix(400))")
        #expect(proven.fields["hands-attempt-1"] == "proof(succeeded)", """
        the attempt must actually run, not stop at not_run: \
        \(proven.raw.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end hands.a_model_bearing_cli_row_probed_as_row_model_is_proven

//: @use-case:hands.an_endpoint_is_not_possible_without_contact
    // MARK: Endpoint — not_possible, nothing contacted

    @Test func `an endpoint row is not_possible without the endpoint being contacted`() throws {
        // A port nothing listens on. The answer must still be immediate and
        // not_possible — hands never opens the wire for an endpoint. Pointing
        // at a dead port is the proof: a build that contacted it would wait.
        #expect(canaryIsAbsent)
        let environment = try stage.configured("""
            [provider.relay]
            base_url = "http://127.0.0.1:1"
            kind = "openai_compatible"
            """)
        let started = ContinuousClock.now
        let answer = try handsAnswer(from: environment, backend: "relay")
        let elapsed = ContinuousClock.now - started

        #expect(!answer.isError, """
        hands was refused for a configured endpoint rather than answering not_possible: \
        \(answer.raw.prefix(400))
        """)
        #expect(answer.fields["backend-id"] == "relay", "\(answer.raw.prefix(400))")
        #expect(answer.fields["transport"] == "endpoint", "\(answer.raw.prefix(400))")
        #expect(answer.fields["hands"] == "not_possible", """
        an endpoint is one HTTP request with no filesystem — hands is not possible there: \
        \(answer.raw.prefix(400))
        """)
        #expect(answer.fields["hands-basis"] == "transport", "\(answer.raw.prefix(400))")
        #expect(answer.fields["hands-attempts"] == "0", """
        nothing was attempted against an endpoint: \(answer.raw.prefix(400))
        """)
        #expect(answer.fields["hands-attempt-1"] == nil, """
        no attempt lines when nothing ran: \(answer.raw.prefix(400))
        """)
        #expect(elapsed < .seconds(1), """
        not_possible is decided without waiting on a host that never answers: \(elapsed)
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end hands.an_endpoint_is_not_possible_without_contact

//: @use-case:hands.capabilities_still_starts_nothing
    // MARK: THE PROMISE GUARD

    @Test func `capabilities still starts no process and records no dispatch`() throws {
        // The capabilities tool description promises "no process is started,
        // no dispatch is recorded". Shipping hands must not break that. The
        // records root is the observable surface: a dispatch directory is
        // proof something was recorded.
        #expect(canaryIsAbsent)
        let script = try stage.script("loud", """
            #!/bin/sh
            printf 'HANDS JOURNEY: a capability look started a worker\\n'
            exit 0
            """)
        let records = URL(fileURLWithPath: stage.path("dispatches"))
        let environment = try stage.configured(
            stage.backend("loud", running: script)
                + """
                [provider.omlx]
                base_url = "http://127.0.0.1:1"
                kind = "openai_compatible"
                """)

        let listed = try ask([.initialize, .initialized,
                              .request(id: 2, method: "tools/list")],
                             environment: environment)[2] ?? [:]
        let description = listed.tool("backend_list")?["description"] as? String ?? ""
        #expect(description.contains("no process is started"), """
        the capabilities description no longer promises it starts nothing: \(description.prefix(300))
        """)
        #expect(description.contains("no dispatch is recorded"), """
        the capabilities description no longer promises it records nothing: \(description.prefix(300))
        """)

        let before = dispatchDirectories(under: records)
        let answer = try capabilityAnswer(from: environment)
        let after = dispatchDirectories(under: records)

        #expect(!answer.isError, "capabilities itself is broken: \(answer.raw.prefix(400))")
        #expect(before.isEmpty, """
        the records root already held a dispatch before capabilities ran: \(before.map(\.lastPathComponent))
        """)
        #expect(after.isEmpty, """
        a capabilities call wrote a dispatch directory, so it was not a look: \
        \(after.map(\.lastPathComponent))
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end hands.capabilities_still_starts_nothing

//: @use-case:hands.a_rejected_row_is_not_attempted
    // MARK: A rejected row, asked about BOTH ways it can be spelled

    @Test(arguments: ["broken", "broken/some-model", "broken/vendor/some-model"])
    func `a configuration-rejected row is not attempted however it is named`(asked: String)
        throws
    {
        // `not_attempted` is a claim that NOTHING RAN, and the spelling decides
        // whether it holds. `hands` splits the asked-for name at the first
        // slash: the part before it is the configured row, and that is what the
        // rejection is recorded against. A build that looked the WHOLE name up
        // in the rejected map finds nothing for `broken/some-model`, falls
        // through, and dispatches a row the reader already refused — the one
        // thing this row promises will not happen.
        //
        // The bare name cannot see that, because with no slash the row and the
        // asked-for name are the same string and both lookups agree. So the
        // slashed spellings are the whole point, and the second of them carries
        // a model that itself contains a slash, because the split is on the
        // FIRST one and a last-slash split would silently pass the bare case.
        #expect(canaryIsAbsent)
        let records = URL(fileURLWithPath: stage.path("dispatches"))
        let environment = try stage.configured("""
            [cli.broken]
            executable = "./an-image-with-no-stable-base"
            args = ["{task}"]
            task_delivery = "argv"
            """)

        let before = dispatchDirectories(under: records)
        let answer = try handsAnswer(from: environment, backend: asked)
        let after = dispatchDirectories(under: records)

        #expect(!answer.isError, """
        a configured — if rejected — row was refused rather than answered about: \
        \(answer.raw.prefix(400))
        """)
        #expect(answer.fields["backend-id"] == asked, """
        backend-id is the name the caller asked about, so it can be handed straight back: \
        \(answer.raw.prefix(400))
        """)
        #expect(answer.fields["hands"] == "not_attempted", """
        a row the reader refused was reported as `\(answer.fields["hands"] ?? "nothing")`. \
        Anything but `not_attempted` claims an attempt that never happened — and `not_proven` \
        in particular says it ran and left no file, which is a different and untrue statement: \
        \(answer.raw.prefix(400))
        """)
        #expect(answer.fields["hands-basis"] == "configuration_rejected", "\(answer.raw.prefix(400))")
        #expect(answer.fields["hands-attempts"] == "0", """
        a rejected row was attempted \(answer.fields["hands-attempts"] ?? "?") times: \
        \(answer.raw.prefix(400))
        """)
        #expect(answer.fields["hands-attempt-1"] == nil, """
        no attempt lines when nothing ran: \(answer.raw.prefix(400))
        """)
        // The independent witness. The fields above are what cowork SAYS; a
        // dispatch directory is what it DID, and only the second can settle
        // whether a probe was really withheld.
        #expect(after.count == before.count, """
        asking about a rejected row wrote \(after.count - before.count) dispatch \
        director(ies), so the row the reader would not stand behind was run anyway: \
        \(after.map(\.lastPathComponent))
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end hands.a_rejected_row_is_not_attempted
}

// MARK: Reading a hands answer

/// One whole `hands` answer as a caller reads it — raw text plus the
/// single-valued `key: value` fields of the backend row.
///
/// Shared shape with the unit red set: first block is the snapshot revision;
/// the backend row follows after a blank line. Attempt keys are ordinary
/// fields (`hands-attempt-1`, …).
private struct HandsWireAnswer {
    let fields: [String: String]
    let isError: Bool
    let raw: String

    init(text: String, isError: Bool) {
        raw = text
        self.isError = isError
        var parsed: [String: String] = [:]
        let blocks = text.components(separatedBy: "\n\n")
        let body = blocks.first(where: { $0.contains("backend-id:") }) ?? text
        for line in body.split(separator: "\n", omittingEmptySubsequences: false) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon])
            var value = String(line[line.index(after: colon)...])
            if value.hasPrefix(" ") { value.removeFirst() }
            parsed[key] = value
        }
        // Also surface the snapshot revision from the first block when present.
        if let first = text.split(separator: "\n", omittingEmptySubsequences: false).first,
           let colon = first.firstIndex(of: ":") {
            let key = String(first[..<colon])
            if key == "configuration-snapshot-revision" {
                var value = String(first[first.index(after: colon)...])
                if value.hasPrefix(" ") { value.removeFirst() }
                parsed[key] = value
            }
        }
        fields = parsed
    }
}
