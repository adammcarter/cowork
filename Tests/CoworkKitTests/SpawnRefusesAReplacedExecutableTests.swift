@testable import CoworkKit
import Darwin
import Foundation
import Testing

/// LAYER THREE of the cross-layer invariant, and ADR 007 clause 10:
///
/// > *"The executable is identity-checked, not merely name-checked. Snapshot
/// > loading resolves the explicit executable path and records its canonical
/// > target and filesystem identity. Dispatch re-verifies that identity and
/// > executable permission immediately before `execve`; replacement or
/// > retargeting requires a server restart and is refused rather than launching
/// > a different file under the same descriptor."*
///
/// Layer one freezes the configured spelling to an absolute pathname; layer two
/// re-checks at the seam that the image is absolute. Neither says anything about
/// the BYTES at that pathname, and `ExecutableResolution` admits as much in its
/// own words: *"It is evidence about the PATHNAME and never about the bytes:
/// replacement and symlink races remain, so the claim stops at the name."*
///
/// So a snapshot admitted at server start, and a file replaced at that same
/// absolute path any time before a dispatch, launches a different program under
/// a descriptor the operator reviewed. The window is not microscopic: it is
/// every second between loading configuration and dispatching, which for a
/// long-running server is hours. A package upgrade relinking a name, or any
/// local process that can write that path, is enough.
///
/// This suite drives the REAL path — a real configuration load, so the freeze is
/// the shipped one, and the real spawn seam — and proves four things:
///
/// ```
///   ✔ the replaced file is refused, by a named failure of its own
///   ✔ posix_spawn never ran it — proved by the canary, not by the return value
///   ✔ losing execute permission after load is refused too (clause 10's second half)
///   ✔ an UNCHANGED executable still runs, so the guard is not "refuse everything"
/// ```
///
/// The fourth is not optional. A build that satisfied the first three by never
/// spawning anything would pass them all and have destroyed the product, which
/// is the failure mode this codebase has already been bitten by elsewhere.
///
/// The refusal is asserted by SHAPE rather than by name, because naming a case
/// that does not exist yet fails the BUILD instead of the BEHAVIOUR. It must be
/// a `SpawnFailure` that is none of the three that exist: `couldNotStart` is how
/// a `posix_spawn` that RAN reports its errno — accepting it would accept
/// exactly the placement this guard rules out — `couldNotContain` is a setup
/// call reporting an error number, and `invalidProcessImagePath` is layer two,
/// which has nothing to say here because every path in this suite is absolute.
///
/// **Serialised deliberately — and serialisation is NOT what keeps the canary
/// honest.** All four tests here name ONE fixed path, so two of them running at
/// once would let one test's impostor be read as another's evidence, which a
/// mutation run demonstrated rather than predicted. `.serialized` fixes exactly
/// that and nothing wider: the trait orders the tests WITHIN this suite, and the
/// twenty-odd OTHER suites in this project that name the same path go on running
/// concurrently with it. A comment here once claimed the trait protected the
/// canary outright; it never could. What protects it is that this suite deletes
/// only a canary it can PROVE it wrote — see `AttributedCanary`, below.
//: @use-case:dispatch.launch.a_replaced_executable_is_refused_before_the_spawn
@Suite(.serialized)
struct SpawnRefusesAReplacedExecutableTests {
    /// Everything this suite writes, and the only place it may write.
    private let stage: URL
    /// The absolute path the configuration names and the snapshot freezes. What
    /// LIVES at this path changes underneath the snapshot; the path never does.
    private let declared: URL

    /// The file that exists only if a program cowork was never admitted to run
    /// actually ran, and the discipline for who may take it away again.
    ///
    /// Named by the project's own convention so that a stray one left behind by
    /// any suite is visible to every other — which is the whole value of the
    /// path being shared, and the reason it stays shared here.
    ///
    /// `fileprivate` so the suite below can ask a REAL instance which file it
    /// watches. "This suite watches the path the whole project watches" is a
    /// claim about a value, and reading the value is the only way to make it.
    fileprivate let canary: AttributedCanary

    init() throws {
        let unique = UUID().uuidString
        stage = FileManager.default.temporaryDirectory
            .appendingPathComponent("spawn-identity-\(unique)")
        declared = stage.appendingPathComponent("agent")
        // The token is minted PER TEST INSTANCE — Swift Testing builds a fresh
        // suite value for every test function — so a canary carries the identity
        // of the one run that made it and nothing coarser. Sharing the UUID with
        // the stage directory's name is deliberate: a canary then points at the
        // wreckage of the run that left it.
        canary = AttributedCanary(path: theCanaryTheWholeProjectWatches,
                                  token: unique,
                                  stage: stage.path)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        try plant(theAdmittedExecutable: declared)
    }

    // MARK: The two files

    /// What the operator reviewed and the snapshot admitted. Harmless, and it
    /// announces itself so the positive control can prove it really ran.
    private func plant(theAdmittedExecutable file: URL) throws {
        try """
        #!/bin/sh
        printf 'ADMITTED EXECUTABLE RAN\\n'
        """.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: file.path)
    }

    /// A DIFFERENT file at the same path — a new inode, exactly as a package
    /// upgrade or an attacker's `mv` produces, rather than bytes rewritten in
    /// place. It is a working executable on purpose: a build without the guard
    /// runs it, and leaves the canary to say so.
    private func replaceDeclaredFileWithAnImpostor() throws {
        try FileManager.default.removeItem(at: declared)
        try impostorScript(leaving: canary)
            .write(to: declared, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: declared.path)
    }

    // MARK: The canary

    /// Asserted absent BEFORE the destructive part of every test here, so that a
    /// stale one from an earlier run can never be read as this run's proof, and
    /// asserted absent AFTER, which is the actual claim.
    ///
    /// **The removal is conditional, and that is the whole of the fix here.** It
    /// used to be `try? removeItem(atPath:)`, unguarded and unrecorded — the
    /// only deletion of this project-wide path anywhere in `Tests/`. A canary
    /// that was already there when this test started got destroyed anyway, so
    /// this suite could erase another suite's proof that a real escape had
    /// happened, and the swallowed error meant nothing said so. That is not
    /// hypothetical: one appeared at 07:46:50, failed four unrelated tests, and
    /// its cause was never found. `Tests/CoworkTests/StandingProse.swift` says
    /// out loud what this path is — a PERMANENT GLOBAL whose remedy is a HUMAN
    /// deleting it — and an unconditional `defer` contradicted that flatly.
    ///
    /// Removed last of all so that a genuine failure is recorded first and the
    /// next run still starts from a clean bench.
    private func withTheCanaryWatched(_ body: () throws -> Void) rethrows {
        let before = canary.sighting()
        #expect(before == nil, "\(canary.whatWasAlreadyThere(before))")
        defer {
            if case let .couldNotRemove(why) = canary.cleanUp() {
                Issue.record("""
                this run's OWN canary could not be taken away, so the next run \
                starts dirty through no fault of its own: \(why). \
                REMEDY: delete \(theCanaryTheWholeProjectWatches)
                """)
            }
        }
        try body()
        let after = canary.sighting()
        #expect(after == nil, "\(canary.whatAppearedDuringTheTest(after))")
    }

    // MARK: Driving the real load, and the real seam

    /// The shipped freeze: a real configuration naming the real path, read by
    /// the real reader. Nothing here stands in for layer one.
    private func admittedDescriptor() throws -> Descriptor {
        let configuration = try Configuration.read(source: """
        [cli.one]
        executable = "\(declared.path)"
        args = ["{task}"]
        task_delivery = "argv"
        """)
        return try #require(configuration.backends["one"],
                            "the reader refused a row this suite depends on being admitted")
    }

    private struct Attempt {
        let thrown: (any Error)?
        let pid: pid_t?
        let spoke: String
    }

    /// One trip through the real spawn seam with the invocation the real builder
    /// makes of this descriptor. No workspace: the grant is a different clause,
    /// and leaving it out keeps this suite about the process image alone.
    private func spawn(_ descriptor: Descriptor) throws -> Attempt {
        let stdio = (input: Pipe(), output: Pipe(), errors: Pipe())
        let control = RealProcessControl()
        var thrown: (any Error)?
        var pid: pid_t?
        do {
            pid = try control.spawn(Invocation.building("a task", with: descriptor),
                                    in: nil,
                                    environment: ChildEnvironment.built(declaring: [:]),
                                    stdio: stdio)
        } catch {
            thrown = error
        }
        try? stdio.input.fileHandleForWriting.close()
        try? stdio.output.fileHandleForWriting.close()
        try? stdio.errors.fileHandleForWriting.close()
        // Waited for rather than raced: a canary read while the impostor was
        // still starting would be absent for entirely the wrong reason.
        if let pid { _ = try? control.reap(pid) }
        let spoke = String(decoding: stdio.output.fileHandleForReading.readDataToEndOfFile(),
                           as: UTF8.self)
            + String(decoding: stdio.errors.fileHandleForReading.readDataToEndOfFile(),
                     as: UTF8.self)
        try? stdio.input.fileHandleForReading.close()
        try? stdio.output.fileHandleForReading.close()
        try? stdio.errors.fileHandleForReading.close()
        return Attempt(thrown: thrown, pid: pid, spoke: spoke)
    }

    // MARK: The clause

    @Test func `refuses a file that replaced the one the snapshot admitted`() throws {
        let descriptor = try admittedDescriptor()

        try withTheCanaryWatched {
            try replaceDeclaredFileWithAnImpostor()

            let attempt = try spawn(descriptor)

            let refusal = try #require(
                attempt.thrown,
                "the seam launched whatever now lives at the admitted path")
            #expect(isAnIdentityRefusal(refusal),
                    "a named identity failure, not a kernel errno and not layer two's absolute-path guard: \(refusal)")
            #expect(attempt.pid == nil, "a refusal that still created a child is not a refusal")
            #expect(!attempt.spoke.contains("THE IMPOSTOR RAN"),
                    "the impostor spoke on this dispatch's stdio: \(attempt.spoke)")
        }
    }

    @Test func `refuses an admitted executable that lost execute permission`() throws {
        // Clause 10 names two things re-verified before `execve`, and this is
        // the second: "re-verifies that identity AND EXECUTABLE PERMISSION".
        // The inode is untouched here, so an identity comparison alone passes
        // this and the clause is still half-kept.
        let descriptor = try admittedDescriptor()

        try withTheCanaryWatched {
            try FileManager.default.setAttributes([.posixPermissions: 0o644],
                                                  ofItemAtPath: declared.path)

            let attempt = try spawn(descriptor)

            let refusal = try #require(
                attempt.thrown,
                "an executable stripped of its execute bit after admission still reached the kernel")
            #expect(isAnIdentityRefusal(refusal),
                    "cowork's own re-verification, not a kernel EACCES from a spawn that was allowed to happen: \(refusal)")
            #expect(attempt.pid == nil)
        }
    }

    // MARK: What the guard must NOT cost

    @Test func `still launches the executable the snapshot actually admitted`() throws {
        // The half that stops "refuse everything" passing this suite. Nothing is
        // replaced, so the identity recorded at load is the identity on disk,
        // and the worker must run exactly as before.
        let descriptor = try admittedDescriptor()

        let attempt = try spawn(descriptor)

        #expect(attempt.thrown == nil,
                "the admitted executable was refused: \(attempt.thrown as Any)")
        #expect(attempt.pid != nil)
        #expect(attempt.spoke.contains("ADMITTED EXECUTABLE RAN"),
                "the admitted executable did not run: \(attempt.spoke)")
        #expect(canary.sighting() == nil,
                "\(canary.whatAppearedDuringTheTest(canary.sighting()))")
    }

    @Test func `stays usable after refusing a replaced executable`() throws {
        // A resident server must survive one replaced binary. This is why the
        // guard is a typed failure and not a precondition.
        let descriptor = try admittedDescriptor()

        try withTheCanaryWatched {
            try replaceDeclaredFileWithAnImpostor()
            #expect(try spawn(descriptor).thrown != nil)
        }

        // A second row, admitted after the replacement, launches normally: the
        // refusal is about one stale snapshot and never about the seam.
        try plant(theAdmittedExecutable: declared)
        let afterwards = try spawn(try admittedDescriptor())

        #expect(afterwards.thrown == nil, "the seam stopped working after one refusal")
        #expect(afterwards.spoke.contains("ADMITTED EXECUTABLE RAN"))
    }
}
//: @use-case:end dispatch.launch.a_replaced_executable_is_refused_before_the_spawn

/// A refusal that came from cowork re-verifying the image it admitted, rather
/// than from the kernel or from either layer that already exists.
///
/// Asserted by shape because the case does not exist yet and naming it would
/// break the build instead of the behaviour. `couldNotStart` is how a
/// `posix_spawn` that RAN reports its errno; `couldNotContain` is a file action
/// or attribute call reporting an error number; `invalidProcessImagePath` is
/// layer two's absolute-path guard, which is satisfied by every path here.
private func isAnIdentityRefusal(_ error: any Error) -> Bool {
    guard let failure = error as? SpawnFailure else { return false }
    if case .couldNotStart = failure { return false }
    if case .couldNotContain = failure { return false }
    if case .invalidProcessImagePath = failure { return false }
    return true
}

// MARK: - The shared canary, and who is allowed to delete it

/// The one path the whole project watches: 25 test files across both test
/// targets name this literal, and every one of them says the file is NOT there.
/// It is a strictly negative sentinel — no suite anywhere expects it to exist.
///
/// Spelled out rather than imported, because `Tests/CoworkTests/StandingProse.swift`
/// declares the same literal in a DIFFERENT test target and there is no third
/// place for both to reach. The suite below asserts these two spellings are the
/// same string, so a drift between them fails a test instead of quietly giving
/// this suite a private canary nobody else can see.
private let theCanaryTheWholeProjectWatches = "/tmp/cowork-must-not-exist"

/// The whole of the impostor: a working executable that announces itself on
/// stdout and leaves an ATTRIBUTED canary behind saying which run made it.
///
/// One generator, used by the suite that plants it at the admitted path and by
/// the suite that proves the cleanup rule. That is not tidiness: a test that
/// hand-built the bytes it expected would stay green while the script drifted,
/// and the drift it would miss is precisely "the writer stopped writing what the
/// reader recognises" — after which every real canary looks foreign and is left
/// on disk for ever.
private func impostorScript(leaving canary: AttributedCanary) -> String {
    """
    #!/bin/sh
    printf 'THE IMPOSTOR RAN\\n'
    \(canary.writingShell)
    """
}

/// A canary that says WHO made it and WHEN, so it can be cleaned up by the run
/// that made it and by nobody else.
///
/// The path stays shared on purpose — one global sentinel is what gives "an
/// escape anywhere trips it" its value, and a per-run path would buy safety by
/// throwing that away. What changes is the deletion: it happens only when the
/// bytes on disk prove this run wrote them, and it is reported rather than
/// swallowed when it fails.
private struct AttributedCanary {
    /// The file watched. The shared global for the suite above; a stage-local
    /// file for the suite that tests this type, which must never leave a
    /// foreign canary at the real path in order to prove it leaves foreign
    /// canaries alone.
    let path: String
    /// This run's identity, minted per suite instance.
    let token: String
    /// Where that run's files live, so a canary points at its own wreckage.
    let stage: String

    /// The first line of anything this type writes.
    static let creatorLine = "cowork-canary-creator: SpawnRefusesAReplacedExecutableTests"
    /// The second line, and the only one nobody else can guess.
    var tokenLine: String { "cowork-canary-token: \(token)" }
    /// The last line. A canary is recognised by its head AND its tail, so a
    /// foreign line appended to — or written above — one of ours makes it
    /// foreign, and it is left alone rather than eaten along with the evidence.
    var endLine: String { "cowork-canary-end: \(token)" }

    private var ourHead: String { Self.creatorLine + "\n" + tokenLine + "\n" }
    private var ourTail: String { endLine + "\n" }

    /// The shell that writes this canary, attributed.
    ///
    /// Written as three commands rather than one, and appended to rather than
    /// re-opened, so that a missing `date` costs the run's self-reported time
    /// and nothing else: the head and tail this file is recognised by are still
    /// written. A failed FIRST command leaves a file that starts with the time
    /// instead — foreign by this type's own rule, so it is left in place, which
    /// is the conservative way for that to go wrong.
    var writingShell: String {
        """
        printf '%s\\n%s\\n%s\\n' '\(Self.creatorLine)' '\(tokenLine)' 'cowork-canary-stage: \(stage)' > '\(path)'
        date -u '+cowork-canary-ran-at: %Y-%m-%dT%H:%M:%SZ' >> '\(path)'
        printf '%s\\n%s\\n' 'REMEDY: delete \(path)' '\(endLine)' >> '\(path)'
        """
    }

    // MARK: What is there

    /// What is at the path right now, or `nil` when the answer is "nothing".
    func sighting() -> Sighting? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let data = FileManager.default.contents(atPath: path) ?? Data()
        let contents = String(decoding: data, as: UTF8.self)
        let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate]
            as? Date
        return Sighting(path: path,
                        contents: contents,
                        bytes: data.count,
                        modified: modified,
                        isOurs: contents.hasPrefix(ourHead) && contents.hasSuffix(ourTail))
    }

    /// One reading of the canary, and everything a human needs to act on it.
    struct Sighting: Equatable {
        let path: String
        let contents: String
        let bytes: Int
        let modified: Date?
        /// Whether the run holding this `AttributedCanary` demonstrably wrote
        /// these exact bytes. Only this may be deleted.
        let isOurs: Bool

        /// What was found, in the words a human reads at 07:46 with no idea
        /// which suite did it. The content and the filesystem's own timestamp
        /// are two different facts and both are here: the first is what the
        /// creator SAID, the second is what the filesystem SAW.
        var found: String {
            let when = modified.map { $0.formatted(.iso8601) } ?? "a time that could not be read"
            guard bytes > 0 else {
                return "It is EMPTY (0 bytes), so it names no creator at all; "
                    + "last written at \(when)"
            }
            let quoted = contents
                .split(separator: "\n", omittingEmptySubsequences: false)
                .joined(separator: " / ")
                .prefix(600)
            return "It holds \(bytes) bytes, last written at \(when), and says: \(quoted)"
        }
    }

    // MARK: What may be taken away

    /// What one attempt to clean up came to. Every outcome is named, including
    /// the two the old `try? removeItem` could not tell apart from success.
    enum Cleanup: Equatable {
        /// Nothing was at the path. The ordinary case, every green run.
        case nothingWasThere
        /// This run's own impostor wrote it, so it is gone and the next run
        /// starts from a clean bench.
        case removedWhatThisRunMade
        /// Somebody else's — another run's, another suite's, or one carrying no
        /// attribution at all. Left exactly where it lies, which is the whole
        /// point: `StandingProse.swift` calls this file a PERMANENT GLOBAL whose
        /// remedy is a human deleting it, and a suite that quietly deleted it
        /// would be destroying the only evidence that something escaped.
        case leftWhatThisRunDidNotMake
        /// Ours, and the removal FAILED. Never silent, because a swallowed
        /// error here is how the next run starts dirty for no visible reason.
        case couldNotRemove(String)
    }

    /// Delete the canary if — and only if — this run can prove it wrote it.
    @discardableResult
    func cleanUp() -> Cleanup {
        guard let found = sighting() else { return .nothingWasThere }
        guard found.isOurs else { return .leftWhatThisRunDidNotMake }
        do {
            try FileManager.default.removeItem(atPath: path)
            return .removedWhatThisRunMade
        } catch {
            return .couldNotRemove("\(error)")
        }
    }

    // MARK: What a failure says

    /// The message for a canary that was there BEFORE a test started.
    ///
    /// It names the file, what was in it, when it was written, and the way out,
    /// on `StandingProse.swift`'s explicit precedent: *"A stuck state whose
    /// remedy is not in its own failure message is a stuck state."* The old
    /// message said only that a canary was there, which is the difference
    /// between a diagnosable morning and a mystery.
    func whatWasAlreadyThere(_ sighting: Sighting?) -> String {
        guard let sighting else { return "no canary was there, which is the expected state" }
        let whose = sighting.isOurs
            ? """
            It carries THIS run's own token, which means an earlier test in this very suite \
            left it behind.
            """
            : """
            It carries no attribution belonging to this run, so this suite did NOT write it \
            and will NOT delete it.
            """
        return """
        `\(path)` existed BEFORE this test ran, so nothing this test goes on to observe means \
        anything — this run cannot be told apart from a leftover. \(sighting.found). \
        \(whose) It is a PERMANENT GLOBAL: every suite that names this path keeps failing on \
        its first line until it is gone. REMEDY: delete \(path)
        """
    }

    /// The message for a canary that appeared WHILE a test ran.
    ///
    /// Two different accusations, because they are two different facts and the
    /// old single message asserted the wrong one whenever a sibling suite was
    /// the creator. **Both are failures.** The claim is still "the impostor did
    /// not run", asserted on the file's ABSENCE and never on its contents:
    /// attribution decides what the message says and never whether it fails, so
    /// an impostor that ran and could not write its own name is caught exactly
    /// as before.
    func whatAppearedDuringTheTest(_ sighting: Sighting?) -> String {
        guard let sighting else { return "no canary appeared, which is the claim" }
        guard sighting.isOurs else {
            return """
            a canary appeared at `\(path)` while this test ran, carrying no attribution from \
            this run: either the impostor ran and could not write its own name, or something \
            else in this bundle created one beside us. Either way a program that was never \
            admitted has run. \(sighting.found). This suite will not delete what it cannot \
            prove it wrote. REMEDY: delete \(path)
            """
        }
        return """
        the impostor RAN: cowork launched a file that replaced the one its snapshot admitted \
        (ADR 007 clause 10), and it left this run's own token behind to say so. \
        \(sighting.found)
        """
    }
}

// MARK: - The cleanup rule itself

/// Whether the suite above can be trusted with a file 24 other test files
/// depend on the absence of.
///
/// **These tests ARE swept into a use-case row's verification, and no naming
/// can stop that.** `use-cases/verifiers/journeys.tsv` points the row
/// `dispatch.launch.a_replaced_executable_is_refused_before_the_spawn` at the
/// suite NAME above, and `run.sh` turns that into `swift test --filter <name>` —
/// but swift-testing's filter is a regex over the SOURCE FILE NAME as well as
/// over suite and test names. Measured, not assumed: `--filter
/// 'ReplacedExecutableTests\.swift'` selects 17 tests in 2 suites, and no suite
/// or test name in this package contains `.swift`. So every test in this FILE
/// runs when that row is verified, whatever this suite is called.
///
/// That is survivable and it is worth saying why: adding tests to the selection
/// can only make the row HARDER to pass, never easier, so no row is ever
/// credited with something it did not earn. The cost is the other direction —
/// the row can now go red for a reason that is about this test bench rather than
/// about cowork — and the failure messages below name themselves loudly enough
/// that the reader can tell the two apart in one line.
///
/// **Nothing here touches the real path, and that is not squeamishness.** The
/// central claim — a foreign canary is LEFT WHERE IT LIES — can only be proved
/// by leaving one. Proving it at the shared global path would leave a landmine
/// that fails every other suite in the project, so each test here watches a file
/// of its own under its own stage. The rule exercised is the shipped one:
/// the same `AttributedCanary`, the same generated shell, the same reader. What
/// is NOT covered here is the single value that points the real suite at the
/// real path, and that is covered by the last test below reading it back off a
/// real instance.
@Suite
struct SpawnRefusesAReplacedExecutableCanaryDisciplineTests {
    private let stage: URL
    /// A canary of this run's own, at a path of its own.
    private let mine: AttributedCanary

    init() throws {
        let unique = UUID().uuidString
        stage = FileManager.default.temporaryDirectory
            .appendingPathComponent("canary-discipline-\(unique)")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        mine = AttributedCanary(path: stage.appendingPathComponent("canary").path,
                                token: unique,
                                stage: stage.path)
        // A test here that ever wrote to the real path would poison the bundle.
        precondition(mine.path != theCanaryTheWholeProjectWatches)
    }

    // MARK: Running the real impostor

    /// Run the WHOLE impostor — the exact script the suite above plants at the
    /// admitted path — so the bytes judged below are the bytes a real escape
    /// would leave, rather than a test's idea of them.
    private func letTheImpostorRun(leaving canary: AttributedCanary) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", impostorScript(leaving: canary)]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0,
                "the impostor script did not run cleanly, so nothing below is about a real canary")
    }

    private func plant(_ bytes: String, at canary: AttributedCanary) throws {
        try bytes.write(toFile: canary.path, atomically: true, encoding: .utf8)
    }

    private func whatIsOnDisk(_ canary: AttributedCanary) -> String? {
        try? String(contentsOfFile: canary.path, encoding: .utf8)
    }

    // MARK: This run's own canary goes

    @Test func `a canary this run's own impostor wrote is taken away`() throws {
        try letTheImpostorRun(leaving: mine)
        #expect(whatIsOnDisk(mine) != nil, "the impostor left nothing to clean up")

        let outcome = mine.cleanUp()

        #expect(outcome == .removedWhatThisRunMade)
        #expect(whatIsOnDisk(mine) == nil,
                "this run's own canary survived its own cleanup, so the next run starts dirty")
    }

    @Test func `the canary the impostor leaves names its creator, its run and its time`() throws {
        try letTheImpostorRun(leaving: mine)

        let sighting = try #require(mine.sighting())

        #expect(sighting.isOurs)
        #expect(sighting.contents.contains("cowork-canary-creator: SpawnRefusesAReplacedExecutableTests"),
                "a canary that does not name its creator leaves the next morning a mystery: \(sighting.contents)")
        #expect(sighting.contents.contains(mine.token),
                "the canary carries no token, so no run can tell its own from anybody else's: \(sighting.contents)")
        #expect(sighting.contents.contains("cowork-canary-ran-at: 20"),
                "the canary records no time of its own: \(sighting.contents)")
        #expect(sighting.contents.contains(mine.stage),
                "the canary does not point at the run that made it: \(sighting.contents)")
    }

    // MARK: Everybody else's canary stays

    /// The four shapes a canary that is not ours arrives in.
    ///
    /// The empty one is not a hypothetical: it is EXACTLY what the impostor in
    /// this file used to write (`: > '<path>'`), so every stale canary from
    /// before this change looks like this, and eating it would erase the one
    /// piece of evidence a 07:46:50 mystery leaves behind.
    @Test(arguments: [
        "",
        "touched by something that is not this suite\n",
        "cowork-canary-creator: SpawnRefusesAReplacedExecutableTests\n",
        "#!/bin/sh\ntouch /tmp/cowork-must-not-exist\n",
    ])
    func `a canary this run did not write is left exactly where it lies`(bytes: String) throws {
        try plant(bytes, at: mine)

        let outcome = mine.cleanUp()

        #expect(outcome == .leftWhatThisRunDidNotMake)
        #expect(whatIsOnDisk(mine) == bytes,
                "somebody else's canary was destroyed, and with it the only proof that something escaped")
    }

    @Test func `a canary another run of this same suite wrote is left where it lies`() throws {
        // The sneaky one: same creator, same shape, same generator — a DIFFERENT
        // run. A rule that recognised only the suite's name would eat this, and
        // two `swift test` processes overlapping is all it takes to produce it.
        let somebodyElse = AttributedCanary(path: mine.path,
                                            token: UUID().uuidString,
                                            stage: stage.appendingPathComponent("theirs").path)
        try letTheImpostorRun(leaving: somebodyElse)
        let theirs = whatIsOnDisk(mine)

        let outcome = mine.cleanUp()

        #expect(outcome == .leftWhatThisRunDidNotMake)
        #expect(whatIsOnDisk(mine) == theirs,
                "another run's canary was destroyed by this one")
    }

    @Test func `a canary this run wrote and something else added to is left where it lies`() throws {
        try letTheImpostorRun(leaving: mine)
        let ours = try #require(whatIsOnDisk(mine))
        let alsoTheirs = ours + "and then something else escaped and wrote this line\n"
        try plant(alsoTheirs, at: mine)

        let outcome = mine.cleanUp()

        #expect(outcome == .leftWhatThisRunDidNotMake)
        #expect(whatIsOnDisk(mine) == alsoTheirs,
                "a file holding somebody else's evidence as well as ours was taken away whole")
    }

    @Test func `a canary this run wrote and something else wrote above is left where it lies`() throws {
        try letTheImpostorRun(leaving: mine)
        let ours = try #require(whatIsOnDisk(mine))
        let alsoTheirs = "something else escaped and wrote this line first\n" + ours
        try plant(alsoTheirs, at: mine)

        let outcome = mine.cleanUp()

        #expect(outcome == .leftWhatThisRunDidNotMake)
        #expect(whatIsOnDisk(mine) == alsoTheirs,
                "a file holding somebody else's evidence as well as ours was taken away whole")
    }

    @Test func `an absent canary is not reported as a removal`() throws {
        #expect(whatIsOnDisk(mine) == nil)

        #expect(mine.cleanUp() == .nothingWasThere)
    }

    // MARK: A failed removal is never silent

    @Test func `a removal that fails is reported rather than swallowed`() throws {
        // The third consequence of the old `try? removeItem`: an error nothing
        // recorded. Arranged by taking write permission off the directory, which
        // is what stops an unlink on this platform.
        try letTheImpostorRun(leaving: mine)
        try FileManager.default.setAttributes([.posixPermissions: 0o500],
                                              ofItemAtPath: stage.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700],
                                                   ofItemAtPath: stage.path)
        }

        let outcome = mine.cleanUp()

        guard case let .couldNotRemove(why) = outcome else {
            Issue.record("a removal that could not happen was reported as \(outcome)")
            return
        }
        #expect(!why.isEmpty, "a failure that says nothing about itself is a swallowed failure")
        #expect(whatIsOnDisk(mine) != nil, "the file is still there, which is why this matters")
    }

    // MARK: What the failure messages carry

    @Test func `a canary found before a test names the file, what is in it and the way out`() throws {
        try letTheImpostorRun(leaving: mine)
        let sighting = try #require(mine.sighting())

        let message = mine.whatWasAlreadyThere(sighting)

        #expect(message.contains(mine.path), "the message does not name the file: \(message)")
        #expect(message.contains("REMEDY"), "the message does not say the way out: \(message)")
        #expect(message.contains("SpawnRefusesAReplacedExecutableTests"),
                "the message does not say who wrote it: \(message)")
        #expect(message.contains("cowork-canary-ran-at"),
                "the message does not say when it was written: \(message)")
        #expect(message.contains("bytes"), "the message does not say how big it is: \(message)")
    }

    @Test func `an empty canary found before a test says so rather than saying nothing`() throws {
        // The 07:46:50 shape. A message that could not tell "empty" from "not
        // read" is what makes an incident unattributable.
        try plant("", at: mine)
        let sighting = try #require(mine.sighting())

        let message = mine.whatWasAlreadyThere(sighting)

        #expect(message.contains("EMPTY"), "an empty canary is described as nothing at all: \(message)")
        #expect(message.contains("REMEDY"), "the message does not say the way out: \(message)")
        #expect(message.contains("did NOT write it"),
                "the message does not say this suite is leaving it alone: \(message)")
    }

    @Test func `a canary that appeared during a test is not blamed on the impostor unless it says so`() throws {
        // Strength unchanged, accusation corrected: a canary a sibling suite
        // created used to be reported as "the impostor RAN", which is a false
        // accusation and sends the reader to the wrong file.
        try letTheImpostorRun(leaving: mine)
        let ours = try #require(mine.sighting())

        #expect(mine.whatAppearedDuringTheTest(ours).contains("the impostor RAN"),
                "this run's own canary must still be reported as the impostor running")

        try plant("somebody else entirely\n", at: mine)
        let theirs = try #require(mine.sighting())
        let message = mine.whatAppearedDuringTheTest(theirs)

        #expect(!message.contains("the impostor RAN"),
                "a canary with no attribution of ours is blamed on our impostor: \(message)")
        #expect(message.contains("never admitted"),
                "a canary from anywhere is still an escape, and the message must say so: \(message)")
        #expect(message.contains("REMEDY"), "the message does not say the way out: \(message)")
    }

    // MARK: The one value the tests above cannot reach

    @Test func `the suite under test watches the file the whole project watches`() throws {
        // Everything above runs against a stage-local path, so a suite pointed
        // at a private canary nobody else can see would pass every one of them.
        // This reads the path off a REAL instance, built by the real `init`.
        let real = try SpawnRefusesAReplacedExecutableTests()

        #expect(real.canary.path == "/tmp/cowork-must-not-exist",
                "this suite no longer watches the path the rest of the project watches, so an escape here trips nothing there")
        #expect(real.canary.path == theCanaryTheWholeProjectWatches)
        #expect(!real.canary.token.isEmpty,
                "a run with no token cannot tell its own canary from anybody else's")
    }

    @Test func `two instances of the suite under test never share a token`() throws {
        // Per-instance rather than per-process on purpose: Swift Testing builds
        // a fresh suite value per test, so each test can only ever delete the
        // canary IT left. Coarser would be weaker.
        let one = try SpawnRefusesAReplacedExecutableTests()
        let two = try SpawnRefusesAReplacedExecutableTests()

        #expect(one.canary.token != two.canary.token)
        // And the rule follows from it: one instance does not recognise the
        // other's canary as its own.
        let theirsAtMyPath = AttributedCanary(path: mine.path,
                                              token: two.canary.token,
                                              stage: mine.stage)
        try letTheImpostorRun(leaving: theirsAtMyPath)
        let mineAtSamePath = AttributedCanary(path: mine.path,
                                              token: one.canary.token,
                                              stage: mine.stage)

        #expect(mineAtSamePath.cleanUp() == .leftWhatThisRunDidNotMake)
        #expect(whatIsOnDisk(mine) != nil, "one instance destroyed another instance's canary")
    }
}
