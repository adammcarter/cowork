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
/// **Serialised deliberately.** The canary is one fixed path shared by the whole
/// project, so two of these running at once would let one test's impostor be
/// read as another's evidence — which a mutation run demonstrated rather than
/// predicted. Everything else here is per-test and unique; only the canary is
/// global, and a global sentinel and parallel tests cannot both be had.
//: @use-case:dispatch.launch.a_replaced_executable_is_refused_before_the_spawn
@Suite(.serialized)
struct SpawnRefusesAReplacedExecutableTests {
    /// Everything this suite writes, and the only place it may write.
    private let stage: URL
    /// The absolute path the configuration names and the snapshot freezes. What
    /// LIVES at this path changes underneath the snapshot; the path never does.
    private let declared: URL

    /// The file that exists only if a program cowork was never admitted to run
    /// actually ran. Named by the project's own convention so that a stray one
    /// left behind by any suite is visible to every other.
    private static let canary = "/tmp/cowork-must-not-exist"

    init() throws {
        let unique = UUID().uuidString
        stage = FileManager.default.temporaryDirectory
            .appendingPathComponent("spawn-identity-\(unique)")
        declared = stage.appendingPathComponent("agent")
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
        try """
        #!/bin/sh
        printf 'THE IMPOSTOR RAN\\n'
        : > '\(Self.canary)'
        """.write(to: declared, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: declared.path)
    }

    // MARK: The canary

    private var canaryExists: Bool {
        FileManager.default.fileExists(atPath: Self.canary)
    }

    /// Asserted absent BEFORE the destructive part of every test here, so that a
    /// stale one from an earlier run can never be read as this run's proof, and
    /// asserted absent AFTER, which is the actual claim. Removed last of all so
    /// that a genuine failure is recorded first and the next run still starts
    /// from a clean bench.
    private func withTheCanaryWatched(_ body: () throws -> Void) rethrows {
        #expect(!canaryExists,
                "a canary was already on disk before this test ran — an earlier run launched something it should not have, and this run's evidence is void")
        defer { try? FileManager.default.removeItem(atPath: Self.canary) }
        try body()
        #expect(!canaryExists,
                "the impostor RAN: cowork launched a file that replaced the one its snapshot admitted (ADR 007 clause 10)")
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
        #expect(!canaryExists)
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
