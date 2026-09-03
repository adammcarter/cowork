import CoworkKit
import Darwin
import Foundation
import Testing

/// The journey for
/// `dispatch.workspace.the_callers_teardown_command_runs_as_argv_and_its_failure_is_recorded`
/// — and the composition-root wiring pin (risk R10): everything the unit
/// suites prove about teardown is worthless if the built binary never wires
/// the runner, so the golden path here drives the real server end to end:
/// the served `teardown` argument, the birth-frozen record, the settle, the
/// hook, the reclaim, and the rendered fact.
///
/// The interactive test is risk R5's pin at the same fidelity: a completed
/// TURN is not a settle, and the directory survives `awaiting_input` however
/// eagerly the dispatch declared its teardown.
@Suite
struct ADeclaredTeardownReclaimsTheDirectoryJourney {
    private let stage: JourneyStage
    private let records: URL
    private let workspaces: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
        workspaces = records.appendingPathComponent("workspaces", isDirectory: true)
    }

    /// A caller's hook: a staged executable bash script, run as the teardown
    /// argv's own image — no `/bin/sh -c`, no wrapper row, exactly the file
    /// the declaration names. Bash, never sh.
    private func hook(_ name: String, body: String) throws -> String {
        let file = URL(fileURLWithPath: stage.path("\(name).sh"))
        try "#!/bin/bash\n\(body)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: file.path)
        return file.path
    }

    private func directories(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey]
        ).filter {
            try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        }.map(\.lastPathComponent).sorted()
    }

    /// A snapshot taken from inside a conversation step, carried out to the
    /// assertion.
    private final class Box<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var held: Value?
        var value: Value? {
            get { lock.withLock { held } }
            set { lock.withLock { held = newValue } }
        }
    }

//: @use-case:dispatch.workspace.the_callers_teardown_command_runs_as_argv_and_its_failure_is_recorded
    @Test func `a succeeded dispatch's declared teardown runs and the directory is gone`()
        throws {
        #expect(canaryIsAbsent)
        let marker = stage.path("order-marker")
        let probe = try hook("probe", body: """
            if [ -d "$1" ]; then echo dir-present > \(marker); else echo dir-absent > \(marker); fi
            """)
        let environment = try stage.configured("""
        [cli.worker]
        executable = "/bin/pwd"
        args = []
        task_delivery = "stdin_raw"
        verdict = "exit_code"

        """)

        // `drain` is the synchronisation: cowork's departure awaits its
        // tracked teardowns after the worker drain, so once the process has
        // exited, every fact is written and every reclaim has run.
        let outcome = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "report the location", "backend": "worker",
                          "workspace": "provisioned",
                          "teardown": ["command": [probe, "{workspace}"]]]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
        ], environment: environment)

        #expect(outcome.exitStatus == 0, "cowork serves, drains its teardown, and exits cleanly")
        let accepted = try #require(outcome.replies[2])
        #expect(!accepted.isError,
                "the declared teardown is a served argument, not a stray key: \(accepted.text)")
        let id = identifier(accepted)
        let ended = try #require(outcome.replies[3]).text
        #expect(fact("state", in: ended) == "succeeded", "\(ended)")

        let spoken = try? String(contentsOfFile: marker, encoding: .utf8)
        #expect(spoken?.trimmingCharacters(in: .whitespacesAndNewlines) == "dir-present", """
            the caller's hook ran FIRST, while its directory still existed — \
            marker: \(spoken ?? "never written")
            """)
        #expect(try directories(in: workspaces) == ["quarantine", "reclaiming"],
                "the provisioned directory is gone from cowork's root")
        #expect(!FileManager.default.fileExists(
                    atPath: workspaces.appendingPathComponent(id).path))

        // A SECOND process reads the fact off the durable record — which is
        // the whole point of writing it down.
        let read = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                           environment: environment)
        let status = try #require(read[2]).text
        #expect(status.contains("teardown-hook-exit: 0"), "\(status)")
        #expect(status.contains("teardown-reclaim: removed"), "\(status)")
        #expect(fact("state", in: status) == "succeeded",
                "teardown never rewrites the outcome. \(status)")
        #expect(canaryIsAbsent)
    }
//: @use-case:end dispatch.workspace.the_callers_teardown_command_runs_as_argv_and_its_failure_is_recorded

    /// A hook that legitimately took the directory with it is reported in the
    /// NEUTRAL word, never in the reclaim protocol's refusal vocabulary.
    ///
    /// `git worktree remove` is the whole reason the hook stage exists, and it
    /// removes the directory itself. That is the story ending WELL, and the
    /// only thing that says so is the word cowork writes down: run the reclaim
    /// protocol against a directory that is already gone and its detach fails
    /// with `ENOENT`, which is indistinguishable at that layer from a rename
    /// cowork REFUSED to make — so the fact would read `refused_not_condemned`
    /// about a teardown that did exactly what it was declared to do, and a
    /// person reading it would go looking for a tree that no longer exists.
    /// The absence is therefore decided BEFORE the protocol is entered at all.
    ///
    /// Driven through the built binary and read back from a SECOND process, for
    /// the reason the golden path above is: a word that never became durable is
    /// a word nobody can act on. That golden path is this test's control —
    /// same field, same reader, a hook that left its directory standing — so
    /// neither a build that answered `already_absent` to everything nor one
    /// that answered `removed` to everything survives the pair.
    @Test func `a hook that removed the directory itself settles in the neutral word`() throws {
        #expect(canaryIsAbsent)
        let removed = stage.path("what-the-hook-removed")
        // The `git worktree remove` story, told against the only directory this
        // hook is ever handed: the one cowork provisioned under its own root.
        // The guard is what makes that a fact rather than a hope — a hook
        // pointed anywhere else refuses and says so, and the exit status below
        // is where that would surface.
        let remover = try hook("remover", body: """
            case "$1" in
              */workspaces/d_*) ;;
              *) echo "not a cowork-provisioned workspace: $1" >&2; exit 3;;
            esac
            echo "$1" > \(removed)
            rm -rf "$1"
            """)
        let environment = try stage.configured("""
        [cli.worker]
        executable = "/bin/pwd"
        args = []
        task_delivery = "stdin_raw"
        verdict = "exit_code"

        """)

        let outcome = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "report the location", "backend": "worker",
                          "workspace": "provisioned",
                          "teardown": ["command": [remover, "{workspace}"]]]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
        ], environment: environment)

        #expect(outcome.exitStatus == 0, "cowork serves, drains its teardown, and exits cleanly")
        let accepted = try #require(outcome.replies[2])
        try #require(!accepted.isError, """
            the dispatch never started, so nothing below is about a reclaim: \(accepted.text)
            """)
        let id = identifier(accepted)
        let ended = try #require(outcome.replies[3]).text
        #expect(fact("state", in: ended) == "succeeded", "\(ended)")

        // The staging's own control: without it every assertion below is about
        // a directory the hook never touched.
        let took = (try? String(contentsOfFile: removed, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        try #require(took?.hasSuffix("/workspaces/\(id)") == true, """
            the hook did not remove the directory it was handed, so the reclaim below had a \
            tree to work on and this test stages nothing — marker: \(took ?? "never written")
            """)

        let read = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                           environment: environment)
        let status = try #require(read[2]).text
        try #require(status.contains("teardown-hook-exit: 0"), """
            the hook refused its own guard or failed, so what the reclaim met is not what \
            this test staged: \(status)
            """)
        #expect(status.contains("teardown-reclaim: already_absent"), """
            a hook that took the directory with it — the whole reason the hook stage exists \
            — was not reported in the neutral word: \(status)
            """)
        #expect(!status.contains("teardown-reclaim: refused"), """
            the reclaim protocol's refusal vocabulary was borrowed for a teardown that ended \
            exactly as declared: \(status)
            """)
        #expect(try directories(in: workspaces) == ["quarantine", "reclaiming"],
                "the hook's own removal left nothing in cowork's live namespace")
        #expect(canaryIsAbsent)
    }

    /// Both operands of the reclaim's name gate are symlink-resolved, so a
    /// records root an operator spelled through a symlink still reclaims.
    ///
    /// The two spellings are made by the product, not by this journey.
    /// `main.swift` reads `COWORK_RECORDS` raw, so `WorkspaceRoot` keeps the
    /// operator's spelling of its own root; the path frozen into the durable
    /// record came back through `FileSystemWorkspaces.resolve`, which resolves
    /// symlinks. At teardown those two meet in one comparison, and resolution
    /// on BOTH sides is the only thing that makes them the same directory. The
    /// doc comment on `canonicalPath` records the leak this closed; nothing
    /// until now would have noticed it coming back.
    ///
    /// The symlink is one this journey makes, and it is an INTERMEDIATE
    /// component of the root for two independent reasons. `/var/folders` is
    /// already a link to `/private/var/folders` and standardisation reconciles
    /// that prefix by itself, so a temporary path proves nothing on its own —
    /// and a root whose FINAL component is a link is refused by
    /// `RecordsRootTrust` before a tool is served, which is exactly the case
    /// its own comment says must stay allowed: intermediate links are ordinary.
    @Test func `a records root spelled through a symlink still reclaims its directory`()
        throws {
        #expect(canaryIsAbsent)
        // One directory, and a second name for the parent it sits in.
        let realSide = URL(fileURLWithPath: stage.path("real-side"), isDirectory: true)
        try FileManager.default.createDirectory(at: realSide, withIntermediateDirectories: true)
        let link = URL(fileURLWithPath: stage.path("through-a-link"))
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: realSide)
        let asSpelled = link.appendingPathComponent("dispatches", isDirectory: true)
        let underTheLink = realSide.appendingPathComponent("dispatches", isDirectory: true)
            .appendingPathComponent("workspaces", isDirectory: true)

        let marker = stage.path("symlinked-root-marker")
        let probe = try hook("symlinked-root-probe", body: """
            if [ -d "$1" ]; then echo dir-present > \(marker); else echo dir-absent > \(marker); fi
            """)
        var environment = try stage.configured("""
        [cli.worker]
        executable = "/bin/pwd"
        args = []
        task_delivery = "stdin_raw"
        verdict = "exit_code"

        """)
        // The operator's spelling, and cowork is never told the other one.
        environment["COWORK_RECORDS"] = asSpelled.path

        let outcome = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "report the location", "backend": "worker",
                          "workspace": "provisioned",
                          "teardown": ["command": [probe, "{workspace}"]]]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
        ], environment: environment)

        #expect(outcome.exitStatus == 0,
                "cowork serves from a records root reached through a symlink and exits cleanly")
        let accepted = try #require(outcome.replies[2])
        try #require(!accepted.isError, """
            the dispatch never started, so nothing below is about a reclaim: \(accepted.text)
            """)
        let id = identifier(accepted)
        let ended = try #require(outcome.replies[3]).text
        #expect(fact("state", in: ended) == "succeeded", "\(ended)")

        let spoken = (try? String(contentsOfFile: marker, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        try #require(spoken == "dir-present", """
            the hook never saw a directory, so the reclaim below had nothing to refuse — \
            marker: \(spoken ?? "never written")
            """)

        let read = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                           environment: environment)
        let status = try #require(read[2]).text
        #expect(status.contains("teardown-reclaim: removed"), """
            the reclaim refused a directory that differed from its own root in nothing but \
            the spelling of an intermediate symlink the operator named: \(status)
            """)
        #expect(!FileManager.default.fileExists(
                    atPath: underTheLink.appendingPathComponent(id).path),
                "the provisioned directory outlived the teardown that was to remove it")
        #expect(try directories(in: underTheLink) == ["quarantine", "reclaiming"],
                "the provisioned directory is gone from cowork's root")
        #expect(canaryIsAbsent)
    }

    @Test func `a widened cancelled tears down during the drain and cowork waits for it`()
        throws {
        // The recorded policy, read where it is hardest to honour: the client
        // leaves while the worker is still running, so cowork claims
        // `cancelled` on its way out — and `cancelled` is in THIS dispatch's
        // recorded set, so the teardown is spawned BY the drain itself.
        //
        // The drain re-reads its tracked teardowns each turn for exactly this
        // reason. A snapshot taken before the workers were stopped would hold
        // nothing, cowork would exit while a hook was mid-run, and the fact —
        // possibly a half-run reclaim with it — would go with the process.
        // Every other test populates the teardowns before shutdown, so that
        // regression would stay green everywhere else.
        #expect(canaryIsAbsent)
        let marker = stage.path("drain-marker")
        let slow = try hook("slow-drain", body: """
            sleep 0.5
            echo "$1" > \(marker)
            """)
        let environment = try stage.configured(stage.backend(
            "lingerer", running: try stage.script("lingerer", "sleep 30")))

        let outcome = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "keep going", "backend": "lingerer",
                          "workspace": "provisioned",
                          "teardown": ["command": [slow, "{workspace}"],
                                       "on": ["succeeded", "cancelled"]]]) },
        ], environment: environment)

        #expect(outcome.exitStatus == 0)
        let id = identifier(try #require(outcome.replies[2]))
        let spoken = (try? String(contentsOfFile: marker, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(spoken?.hasSuffix(id) == true, """
            the hook ran to completion before cowork left, on the directory it was \
            handed — marker: \(spoken ?? "never written")
            """)
        #expect(!FileManager.default.fileExists(
                    atPath: workspaces.appendingPathComponent(id).path),
                "and the reclaim behind it ran too, rather than going with the process")

        let read = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                           environment: environment)
        let status = try #require(read[2]).text
        #expect(fact("state", in: status) == "cancelled", "\(status)")
        #expect(status.contains("teardown-reclaim: removed"), """
            the fact is durable before cowork exits, so a later reader is told what \
            happened rather than finding a directory gone and no account of it: \(status)
            """)
        #expect(canaryIsAbsent)
    }
//: @use-case:dispatch.workspace.unresolved_evidence_holds_the_directory
    @Test func `a completed turn keeps the directory and only the committed settle releases it`()
        throws {
        // Risk R5. An interactive dispatch between turns is `awaiting_input`
        // — a LIVE worker whose settlement is still pending — and however
        // eagerly its teardown was declared, a turn is not a settle. Only
        // `finish`, which commits the ending and settles its evidence, may
        // release the directory.
        #expect(canaryIsAbsent)
        let environment = try stage.configured(stage.interactiveBackend(
            "chatty", running: try stage.script("chatty", echoingSessionWorker)))

        let presentBetweenTurns = Box<Bool>()
        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("turn one"), "backend": "chatty",
                          "workspace": "provisioned", "interactive": true,
                          "teardown": ["command": ["/usr/bin/true", "{workspace}"]]]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { [workspaces] replies in
                // Between turns, from inside the live session: the worker is
                // awaiting input, and its directory must still be there.
                let directory = workspaces
                    .appendingPathComponent(dispatched(replies, at: 2), isDirectory: true)
                presentBetweenTurns.value =
                    FileManager.default.fileExists(atPath: directory.path)
                return .call(id: 4, "dispatch_finish",
                             ["id": dispatched(replies, at: 2), "expected_turn_id": 1])
            },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
        ], environment: environment)

        let awaiting = try #require(replies[3]).text
        #expect(fact("state", in: awaiting) == "awaiting_input", "\(awaiting)")
        #expect(presentBetweenTurns.value == true, """
            a completed TURN triggers no teardown: the record is live, its settlement \
            pending, and the directory is the worker's for the whole conversation
            """)

        let id = dispatched(replies, at: 2)
        let closed = try #require(replies[5]).text
        #expect(fact("state", in: closed) == "succeeded", "\(closed)")
        #expect(!FileManager.default.fileExists(
                    atPath: workspaces.appendingPathComponent(id).path),
                "the committed settle behind `finish` is what releases the directory")
        #expect(try directories(in: workspaces) == ["quarantine", "reclaiming"])
        #expect(canaryIsAbsent)
    }
//: @use-case:end dispatch.workspace.unresolved_evidence_holds_the_directory

    @Test func `a teardown object without its command is refused naming the missing half`()
        throws {
        // The one-object shape makes a standalone endings list unrepresentable
        // as two keys; what remains representable is an object missing its
        // `command`, and the transport refuses it naming that field — the way
        // a malformed `acknowledge_changed_backend` is refused — before the
        // dispatcher, the workspace, or anything else is touched.
        let environment = try stage.configured("""
        [cli.worker]
        executable = "/bin/pwd"
        args = []
        task_delivery = "stdin_raw"

        """)
        let replies = try ask([
            .initialize, .initialized,
            .call(id: 2, "dispatch_start",
                  ["intent": "a journey dispatch", "task": "work", "backend": "worker", "workspace": "provisioned",
                   "teardown": ["on": ["succeeded", "failed"]]]),
        ], environment: environment)

        let refused = try #require(replies[2])
        #expect(refused.isError)
        #expect(refused.text.hasPrefix("refused: "), "\(refused.text)")
        #expect(refused.text.contains("command"),
                "the refusal names the missing half of the object: \(refused.text)")
        #expect(try directories(in: workspaces).isEmpty
                    || directories(in: workspaces) == ["quarantine", "reclaiming"],
                "the refusal happens before anything is provisioned")
        #expect(canaryIsAbsent)
    }

    /// `{workspace}` is substituted WHOLE-ELEMENT, so an argument that merely
    /// CONTAINS the token reaches the hook verbatim.
    ///
    /// Driven at `TeardownRunner` rather than through a live `dispatch`, and
    /// that is the honest layer rather than a convenient one. The declaration
    /// gate refuses `--dir={workspace}` by name at the door, so no caller can
    /// mint a record carrying it. What CAN carry it is the store: `tearDown`
    /// treats a stored declaration as untrusted and re-asks exactly three
    /// things of the bytes — something to run, an absolute image, no NUL — and
    /// the entanglement rule is not among them. So a record spelled this way
    /// reaches `runHook` in the shipped product, and `runHook` is where a
    /// substring substitution would grow a real path inside an argument the
    /// caller wrote. Same precedent as the resumed reclaim below: where the
    /// rule is only reachable underneath, the journey goes there.
    ///
    /// The bare `{workspace}` beside it is the control. Without it a build that
    /// stopped substituting altogether would satisfy the first assertion and
    /// prove nothing.
    @Test func `a stored teardown argument that merely contains the token reaches the hook whole`()
        async throws {
        #expect(canaryIsAbsent)
        let root = try WorkspaceRoot(at: workspaces)
        let id = DispatchID(value: "d_C15ENTANGLED")
        let provisioned = try root.provision(for: id)
        let marker = stage.path("argv-marker")
        // Every argument as the hook itself received it, one per line, read
        // from the hook's own argv rather than from anything cowork said.
        let echo = try hook("argv-echo", body: """
            printf '%s\\n' "$@" > \(marker)
            """)

        let torn = await TeardownRunner(control: RealProcessControl(), root: root)
            .tearDown(DispatchRecord(
                id: id, backend: "helper", task: "work",
                workspace: ResolvedWorkspace(path: provisioned.path.path,
                                             identity: provisioned.identity),
                provisioned: true,
                teardown: TeardownDeclaration(
                    argv: [echo, "--dir={workspace}", "{workspace}"])))

        try #require(torn.hook?.exit == 0, """
            the hook did not run, so nothing below is about what it was handed: \
            \(String(describing: torn.hook))
            """)
        let handed = try #require(try? String(contentsOfFile: marker, encoding: .utf8),
                                  "the hook never wrote its argv down")
            .split(separator: "\n").map(String.init)
        #expect(handed == ["--dir={workspace}", provisioned.path.path], """
            an argument that merely CONTAINS {workspace} was expanded instead of passed \
            through, so a caller's own bytes can grow a real path inside them: \(handed)
            """)
        #expect(torn.reclaim == .removed, "\(String(describing: torn.reclaim))")
        #expect(canaryIsAbsent)
    }

    @Test func `follow_up refuses the teardown key as one it does not declare`() throws {
        // GUARD — green now and it must stay green: a follow-up inherits its
        // predecessor's workspace and cannot acquire a teardown of its own.
        // The declared-keys gate is what keeps that structural, exactly as it
        // was for the deleted `provision` key.
        let environment = try stage.configured("""
        [cli.worker]
        executable = "/bin/pwd"
        args = []
        task_delivery = "stdin_raw"

        """)
        let replies = try ask([
            .initialize, .initialized,
            .call(id: 2, "dispatch_resume",
                  ["intent": "a journey dispatch", "id": "d_nobody", "task": "more",
                   "teardown": ["command": ["/usr/bin/true"]]]),
        ], environment: environment)

        let refused = try #require(replies[2])
        #expect(refused.isError)
        #expect(refused.text.contains("`teardown` is not an argument it declares"),
                "the stray key stops at the declared-keys gate: \(refused.text)")
        #expect(canaryIsAbsent)
    }

    // MARK: What a condemnation record already on disk authorises

    private enum StagingFault: Error { case cannotIdentify(String) }

    private func entries(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }

    /// What the reclaim protocol means by a directory's identity, read the way
    /// the protocol itself reads it — `lstat`, and the device narrowed through
    /// `UInt32` exactly as `WorkspaceRoot` narrows it.
    ///
    /// Taken off a real directory rather than invented, so the arm that stages a
    /// FOREIGN identity stages one a filesystem could actually have issued, and
    /// differs from the true one in the inode alone.
    private func identity(of path: URL) throws -> (device: UInt64, inode: UInt64) {
        var attributes = stat()
        guard lstat(path.path, &attributes) == 0 else {
            throw StagingFault.cannotIdentify(path.path)
        }
        return (UInt64(UInt32(bitPattern: attributes.st_dev)), UInt64(attributes.st_ino))
    }

    /// The durable authority to delete a tree, hand-written the way a crashed
    /// reclaim leaves it: a record FILE keyed by the detached entry's own name,
    /// carrying the `leaf` it is authority over and the identity that leaf must
    /// have.
    ///
    /// Filename, leaf and identity are three independent statements here on
    /// purpose. The filename is only how the record is FOUND; what decides is
    /// whether the leaf and identity inside it are the ones the reclaim now
    /// resuming would itself have written.
    private func condemn(_ entry: String, naming leaf: String, identifying tree: URL) throws {
        let (device, inode) = try identity(of: tree)
        let record: [String: Any] = ["leaf": leaf,
                                     "identity": ["device": device, "inode": inode]]
        try JSONSerialization.data(withJSONObject: record)
            .write(to: workspaces.appendingPathComponent(".workspace-condemn.\(entry)"))
    }

    /// The condemnation record the resuming sweep finds ALREADY sitting beside
    /// the tree it is about to condemn.
    ///
    /// Finding one there is not by itself news, and must not be treated as
    /// news: the protocol writes the record and then renames, so a crash in
    /// between leaves exactly this state and resuming means finishing that same
    /// operation. What decides is whether the record found IS the authority
    /// this sweep would write — same leaf, same filesystem identity. Anything
    /// else was written about some other operation, or by nobody entitled to,
    /// and it is not a licence to delete this tree.
    enum ThePreExistingAuthority: String, CaseIterable, Sendable {
        /// The crash the record exists for: exactly the authority this sweep is
        /// about to write. The positive control, and the arm that stops the rule
        /// collapsing into "refuse whenever a record is already there" — without
        /// it, a build that never resumed anything would satisfy the other
        /// three.
        case theSameAuthorityAgain
        /// The value's neighbour on one side: the right leaf, the identity of a
        /// different directory. What is left behind when the tree a record was
        /// written about has since been replaced under that name.
        case aDifferentDirectorysIdentity
        /// Its neighbour on the other: this tree's real identity, under a leaf
        /// that names a different tree. Authority over something else.
        case anotherTreesLeaf
        /// No record at all — the ordinary, uncrashed path, and the second
        /// control: it is what makes the two refusals above attributable to the
        /// record's CONTENT rather than to the sweep never reaching this tree.
        case noRecordAtAll

        var authorisesRemoval: Bool {
            self == .theSameAuthorityAgain || self == .noRecordAtAll
        }
    }

    /// A stranded tree is deleted only where a condemnation record already on
    /// disk is the same authority the reclaim resuming over it would write.
    ///
    /// The record is the durable licence to delete, and the only legitimate way
    /// to meet one already written is to be resuming the identical operation
    /// after a crash between the write and the rename. A build that accepted any
    /// record found at that name would take a stale one — naming a tree since
    /// replaced — or a planted one as authority over whatever now stands there,
    /// which is a delete cowork never decided on.
    ///
    /// Driven through the built binary, because that is where the rule is
    /// reachable and where its consequence is: the startup sweep walks
    /// `quarantine/`, and the entry name it finds there is a name a previous
    /// run's crash could genuinely have left a record under. The dispatch-time
    /// `reclaim` mints a fresh UUID for every detach, so no record can honestly
    /// be waiting at that name; this route is the one a test can stage without
    /// racing the code it is testing. The composition root discards the sweep's
    /// outcome list, so the difference is read where a caller could read it —
    /// off the filesystem, after cowork has served and gone.
    @Test(arguments: ThePreExistingAuthority.allCases)
    func `a resumed reclaim deletes only where the record already there is its own`(
        _ arm: ThePreExistingAuthority
    ) throws {
        #expect(canaryIsAbsent)
        let environment = try stage.configured("""
        [cli.worker]
        executable = "/bin/pwd"
        args = []
        task_delivery = "stdin_raw"
        verdict = "exit_code"

        """)
        let root = try WorkspaceRoot(at: workspaces)
        let quarantine = workspaces.appendingPathComponent("quarantine", isDirectory: true)
        let reclaiming = workspaces.appendingPathComponent("reclaiming", isDirectory: true)

        // Provisioned for real, so the provision record carries the identity the
        // sweep will judge the tree by, then stranded in `quarantine/` under a
        // detached name — the state a crash between the detach and the delete
        // leaves, and the state that puts the sweep on the road to condemning
        // it.
        let provisioned = try root.provision(for: DispatchID(value: "d_C06RESUME"))
        let kept = "only the authority this tree was condemned under may remove it"
        try kept.write(to: provisioned.path.appendingPathComponent("keepsake"),
                       atomically: true, encoding: .utf8)
        let entry = "\(provisioned.id.value)-crash"
        let stranded = quarantine.appendingPathComponent(entry, isDirectory: true)
        try FileManager.default.moveItem(at: provisioned.path, to: stranded)

        // A live directory belonging to another dispatch, sharing no name prefix
        // with the stranded one. Nothing staged here is authority over it.
        let bystander = try root.provision(for: DispatchID(value: "d_C06LIVE"))
        let live = "a live directory, never any record's to condemn"
        try live.write(to: bystander.path.appendingPathComponent("keepsake"),
                       atomically: true, encoding: .utf8)

        // Somewhere real to take a foreign identity from, so the arm that stages
        // the wrong one is wrong about the inode and about nothing else.
        let elsewhere = URL(fileURLWithPath: stage.path("another-directory-entirely"),
                            isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)

        switch arm {
        case .theSameAuthorityAgain:
            try condemn(entry, naming: entry, identifying: stranded)
        case .aDifferentDirectorysIdentity:
            try condemn(entry, naming: entry, identifying: elsewhere)
        case .anotherTreesLeaf:
            try condemn(entry, naming: "\(bystander.id.value)-crash", identifying: stranded)
        case .noRecordAtAll:
            break
        }
        let keepsake = stranded.appendingPathComponent("keepsake")
        try #require(FileManager.default.fileExists(atPath: keepsake.path), """
            the tree was not stranded with its keepsake, so this arm asserts on a world it \
            never staged
            """)

        let outcome = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .request(id: 2, method: "tools/list") },
        ], environment: environment)

        #expect(outcome.exitStatus == 0, "cowork serves, sweeps, and exits cleanly")
        if arm.authorisesRemoval {
            #expect(!FileManager.default.fileExists(atPath: stranded.path), """
                a condemnation record that is this reclaim's own did not let it finish, so the \
                refusals below are satisfied by a sweep that condemns nothing at all
                """)
            #expect(try entries(in: quarantine).isEmpty,
                    "the resumed reclaim finishes rather than leaving the tree detached")
        } else {
            #expect((try? String(contentsOf: keepsake, encoding: .utf8)) == kept, """
                the sweep deleted a tree on the authority of a condemnation record that carried \
                \(arm.rawValue) — a record already at the name is not the same thing as the \
                record this reclaim would have written
                """)
            #expect(try entries(in: quarantine) == [entry], """
                the tree a mismatched record could not authorise was moved on anyway rather than \
                left detached where it stood
                """)
        }
        #expect(try entries(in: reclaiming).isEmpty, """
            the sweep left a reclaim in flight for a tree whose pre-existing record carried \
            \(arm.rawValue)
            """)
        #expect((try? String(contentsOf: bystander.path.appendingPathComponent("keepsake"),
                             encoding: .utf8)) == live,
                "a live directory the sweep had no record about was disturbed")
        #expect(try directories(in: workspaces)
                == [bystander.id.value, "quarantine", "reclaiming"].sorted(),
                "the live workspace namespace gained or lost a directory during the sweep")
        #expect(canaryIsAbsent)
    }

    // MARK: What the reclaim's two identity gates each decide

    /// The identity a SETTLED record carries into the reclaim.
    ///
    /// The dispatch record freezes its workspace's identity at birth and the
    /// teardown spends it at settle, an interval a whole worker's lifetime
    /// long, so the value arriving at the reclaim is a claim about a directory
    /// as it WAS. The durable provision record is cowork's own separate account
    /// of what it made under that name, and the two agreeing is the entire
    /// authority for the detach that follows.
    enum TheIdentityTheSettledRecordCarries: String, CaseIterable, Sendable {
        /// The one cowork provisioned the directory under. The positive
        /// control, and the arm that stops the rule collapsing into "refuse
        /// every reclaim" — without it a build that detached nothing at all
        /// would satisfy the refusal below.
        case theOneCoworkProvisionedTheDirectoryUnder
        /// One the provision record never wrote down, differing in the inode
        /// and in nothing else. The shape a record damaged in the store has,
        /// and the shape a record frozen about a directory that has since been
        /// replaced and re-provisioned has.
        case oneTheProvisionRecordNeverWroteDown

        var authorisesRemoval: Bool { self == .theOneCoworkProvisionedTheDirectoryUnder }
    }

    /// The reclaim detaches nothing while the settled record's identity and the
    /// durable provision record are about different directories.
    ///
    /// This is the FIRST gate, and it is the only one that can still refuse
    /// without having moved anything: everything after it acts on a tree
    /// already renamed out of the live namespace. A build that waved a
    /// disagreeing pair through would detach on the strength of a value that is
    /// not cowork's own account of the directory, and the check AFTER the
    /// detach compares the tree against that same provision record — which
    /// agrees with it — so nothing further down would notice.
    ///
    /// Driven at `TeardownRunner.tearDown`, because that is where the shipped
    /// product BUILDS the grant out of stored bytes rather than from
    /// `provision`. It is the only place in cowork where a value the reclaim
    /// did not mint itself reaches this gate, so it is where an identity the
    /// provision record never wrote down can honestly arrive.
    @Test(arguments: TheIdentityTheSettledRecordCarries.allCases)
    func `a reclaim refuses a settled identity the provision record never wrote down`(
        _ arm: TheIdentityTheSettledRecordCarries
    ) async throws {
        #expect(canaryIsAbsent)
        let root = try WorkspaceRoot(at: workspaces)
        let quarantine = workspaces.appendingPathComponent("quarantine", isDirectory: true)
        let reclaiming = workspaces.appendingPathComponent("reclaiming", isDirectory: true)

        let id = DispatchID(value: "d_C04GATEONE")
        let provisioned = try root.provision(for: id)
        let kept = "only a record about THIS directory may authorise its detach"
        let keepsake = provisioned.path.appendingPathComponent("keepsake")
        try kept.write(to: keepsake, atomically: true, encoding: .utf8)

        // Wrong in the inode alone, so a refusal here cannot be about a device,
        // a pathname, or a leaf.
        let carried: FileIdentity = switch arm {
        case .theOneCoworkProvisionedTheDirectoryUnder:
            provisioned.identity
        case .oneTheProvisionRecordNeverWroteDown:
            FileIdentity(device: provisioned.identity.device,
                         inode: provisioned.identity.inode &+ 1)
        }

        let torn = await TeardownRunner(control: RealProcessControl(), root: root)
            .tearDown(DispatchRecord(
                id: id, backend: "helper", task: "work",
                workspace: ResolvedWorkspace(path: provisioned.path.path, identity: carried),
                provisioned: true,
                teardown: TeardownDeclaration(argv: ["/usr/bin/true"])))

        try #require(torn.hook?.exit == 0, """
            the hook did not run, so the reclaim below is not the one this arm staged: \
            \(String(describing: torn.hook))
            """)
        if arm.authorisesRemoval {
            #expect(torn.reclaim == .removed, """
                the settled identity cowork itself provisioned the directory under did not \
                authorise its reclaim, so the refusal below is satisfied by refusing \
                everything: \(String(describing: torn.reclaim))
                """)
            #expect(!FileManager.default.fileExists(atPath: provisioned.path.path),
                    "the authorised reclaim finished rather than leaving the tree behind")
        } else {
            #expect(torn.reclaim == .refusedNotCondemned, """
                a settled identity the provision record never wrote down was not refused: \
                \(String(describing: torn.reclaim))
                """)
            #expect((try? String(contentsOf: keepsake, encoding: .utf8)) == kept, """
                the tree was detached and deleted on the strength of a settled identity that \
                is not the one cowork's own provision record says it made
                """)
            #expect(try directories(in: workspaces)
                    == [id.value, "quarantine", "reclaiming"], """
                    the refused tree left the live workspace namespace anyway
                    """)
        }
        #expect(try entries(in: quarantine).isEmpty,
                "the reclaim left the tree detached in quarantine for \(arm.rawValue)")
        #expect(try entries(in: reclaiming).isEmpty,
                "the reclaim left a delete in flight for \(arm.rawValue)")
        #expect(canaryIsAbsent)
    }

    /// What the detach turns out to have been holding, once the tree is in
    /// `quarantine/` and can be looked at without a name anyone else can move.
    enum WhatTheDetachTurnsUpHolding: String, CaseIterable, Sendable {
        /// The directory cowork provisioned, still itself. The positive
        /// control: without it, "put everything back, always" satisfies the
        /// other arm.
        case theDirectoryCoworkProvisioned
        /// A different directory standing at the same name — same path, same
        /// provision record, another inode. What is there when something else
        /// took the name after cowork provisioned it.
        case aDirectorySomethingElseMadeUnderTheName

        var isTheRecordedTree: Bool { self == .theDirectoryCoworkProvisioned }
    }

    /// A detached tree that is not the one the provision record describes is
    /// renamed BACK, never condemned.
    ///
    /// This is the check AFTER the rename into `quarantine/`, and it is the
    /// last chance to notice a substitution: from here the tree is condemned by
    /// a durable record and removed recursively. `.mismatch(repaired:)` is the
    /// protocol's word for undoing a detach it should not have made, and a
    /// build that only asked whether SOMETHING was there would answer it by
    /// deleting a tree cowork never made and no record accounts for.
    ///
    /// Same layer as the gate above and for the same reason: `tearDown` is
    /// where the product spends a stored grant, and the replacement is made
    /// beside the name and moved into it so the new directory's inode cannot be
    /// the removed one's handed back.
    @Test(arguments: WhatTheDetachTurnsUpHolding.allCases)
    func `a detached tree that is not the recorded one is put back rather than condemned`(
        _ arm: WhatTheDetachTurnsUpHolding
    ) async throws {
        #expect(canaryIsAbsent)
        let root = try WorkspaceRoot(at: workspaces)
        let quarantine = workspaces.appendingPathComponent("quarantine", isDirectory: true)
        let reclaiming = workspaces.appendingPathComponent("reclaiming", isDirectory: true)

        let id = DispatchID(value: "d_C05DETACHED")
        let provisioned = try root.provision(for: id)
        let kept = "the tree standing at this name when the reclaim came for it"
        let keepsake = provisioned.path.appendingPathComponent("keepsake")

        if arm.isTheRecordedTree {
            try kept.write(to: keepsake, atomically: true, encoding: .utf8)
        } else {
            let replacement = URL(fileURLWithPath: stage.path("made-under-the-same-name"),
                                  isDirectory: true)
            try FileManager.default.createDirectory(at: replacement,
                                                    withIntermediateDirectories: true)
            try kept.write(to: replacement.appendingPathComponent("keepsake"),
                           atomically: true, encoding: .utf8)
            try FileManager.default.removeItem(at: provisioned.path)
            try FileManager.default.moveItem(at: replacement, to: provisioned.path)
            let standing = try identity(of: provisioned.path)
            try #require(standing.inode != provisioned.identity.inode, """
                the replacement was handed the removed directory's own inode, so this arm \
                stages no substitution at all and asserts on a world it never made
                """)
        }

        let torn = await TeardownRunner(control: RealProcessControl(), root: root)
            .tearDown(DispatchRecord(
                id: id, backend: "helper", task: "work",
                workspace: ResolvedWorkspace(path: provisioned.path.path,
                                             identity: provisioned.identity),
                provisioned: true,
                teardown: TeardownDeclaration(argv: ["/usr/bin/true"])))

        try #require(torn.hook?.exit == 0, """
            the hook did not run, so the reclaim below is not the one this arm staged: \
            \(String(describing: torn.hook))
            """)
        if arm.isTheRecordedTree {
            #expect(torn.reclaim == .removed, """
                the directory cowork provisioned, unchanged, was not reclaimed — so the repair \
                below is satisfied by a build that puts everything back: \
                \(String(describing: torn.reclaim))
                """)
            #expect(!FileManager.default.fileExists(atPath: provisioned.path.path),
                    "the recorded tree survived the reclaim that was to remove it")
        } else {
            #expect(torn.reclaim == .mismatchRepaired, """
                a detached tree that is not the one the provision record describes came to \
                \(String(describing: torn.reclaim)) rather than being put back
                """)
            #expect((try? String(contentsOf: keepsake, encoding: .utf8)) == kept, """
                the directory standing at cowork's recorded name was CONDEMNED and deleted \
                after the detach found it was not the one the provision record describes
                """)
            #expect(try directories(in: workspaces)
                    == [id.value, "quarantine", "reclaiming"], """
                    the substituted tree was not renamed back to the name it was detached from
                    """)
        }
        #expect(try entries(in: quarantine).isEmpty,
                "the reclaim left the tree detached in quarantine for \(arm.rawValue)")
        #expect(try entries(in: reclaiming).isEmpty,
                "the reclaim left a delete in flight for \(arm.rawValue)")
        #expect(canaryIsAbsent)
    }
}
