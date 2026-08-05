@testable import CoworkKit
import Darwin
import Foundation
import Testing

/// LAYER TWO of the cross-layer invariant, and the test the round-4 review
/// specifies: bypass the reader entirely, plant an executable in the workspace,
/// drive the REAL spawn seam, and prove four things together.
///
/// ```
///   ✔ the named refusal comes back
///   ✔ posix_spawn never ran the image
///   ✔ the planted executable leaves no sentinel and no output
///   ✔ the seam is still usable afterwards
/// ```
///
/// The third is what separates "we refused" from "we ran it and then objected",
/// and the fourth is why the guard is a TYPED FAILURE and never a precondition:
/// reaching it means an invariant the reader was supposed to keep has already
/// been broken, and killing the process would deny service to every other
/// dispatch on the strength of one bad row.
///
/// The refusal is asserted by SHAPE rather than by name, because naming a case
/// that does not exist yet would fail the build instead of the behaviour: it
/// must be a `SpawnFailure` that is NEITHER `couldNotStart` — how a kernel
/// refusal arrives, which would mean the image reached `posix_spawn` — NOR
/// `couldNotContain`, which is a setup call reporting an error number. A third,
/// dedicated case (`invalidProcessImagePath` or equivalent) carrying the
/// invariant's provenance is what green must add.
///
/// Everything this suite plants lives under its own temporary directory: the
/// impostors, their sentinel, and the workspace they are planted in. The
/// impostor is deliberately a working executable, so a build without the guard
/// SUCCEEDS in running it — which is exactly what the reproduction showed and
/// what this suite must go red on until the seam refuses.
//: @use-case:dispatch.launch.the_spawn_seam_refuses_a_non_absolute_process_image
@Suite
struct SpawnRefusesANonAbsoluteImageTests {
    /// Everything this suite writes, and the only place it may write.
    private let stage: URL
    /// What a caller would have granted: the directory `posix_spawn` is put
    /// into by the fchdir file action, and therefore the directory a
    /// non-absolute process image is resolved against.
    private let workspace: URL
    /// The file that only exists if a planted executable actually ran.
    private let sentinel: URL

    init() throws {
        let unique = UUID().uuidString
        stage = FileManager.default.temporaryDirectory
            .appendingPathComponent("spawn-seam-\(unique)")
        workspace = stage.appendingPathComponent("workspace")
        sentinel = stage.appendingPathComponent("sentinel")

        try FileManager.default.createDirectory(
            at: workspace.appendingPathComponent("tools"), withIntermediateDirectories: true)
        // One impostor per shape a non-absolute image can take: at the
        // workspace root (`claude` and `./claude`), below it (`tools/claude`),
        // and beside it (`../claude`). Every one of them is reachable from the
        // child's working directory, and every one of them runs today.
        for place in ["workspace/claude", "workspace/tools/claude", "claude"] {
            try plantImpostor(at: stage.appendingPathComponent(place))
        }
    }

    /// A working executable that announces itself and leaves proof.
    private func plantImpostor(at file: URL) throws {
        try """
        #!/bin/sh
        printf 'CAPABILITY JOURNEY: the impostor ran\\n'
        : > '\(sentinel.path)'
        """.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: file.path)
    }

    // MARK: Driving the real seam

    private enum Fixture: Error { case couldNotOpenTheWorkspace }

    /// The workspace as a grant: opened once and held, exactly as
    /// `FileSystemWorkspaces` hands it over, so the spawn gets a real fchdir
    /// file action rather than a stand-in.
    private func grant() throws -> ResolvedWorkspace {
        let opened = open(workspace.path, O_DIRECTORY | O_CLOEXEC)
        guard opened >= 0 else { throw Fixture.couldNotOpenTheWorkspace }
        var attributes = stat()
        guard fstat(opened, &attributes) == 0 else {
            Darwin.close(opened)
            throw Fixture.couldNotOpenTheWorkspace
        }
        return ResolvedWorkspace(
            path: workspace.path,
            identity: FileIdentity(device: UInt64(UInt32(bitPattern: attributes.st_dev)),
                                   inode: UInt64(attributes.st_ino)),
            directory: OpenDirectory(opened))
    }

    /// What one trip through the real seam came to.
    private struct Attempt {
        let thrown: (any Error)?
        let pid: pid_t?
        /// Everything the child wrote, which is empty when there was no child.
        let spoke: String
    }

    private func attempt(_ executable: String, arguments: [String] = [],
                         inTheWorkspace: Bool = true) throws -> Attempt {
        let stdio = (input: Pipe(), output: Pipe(), errors: Pipe())
        let granted = inTheWorkspace ? try grant() : nil
        defer { granted?.directory?.close() }

        let control = RealProcessControl()
        var thrown: (any Error)?
        var pid: pid_t?
        do {
            pid = try control.spawn(Invocation(executable: executable, arguments: arguments),
                                    in: granted,
                                    environment: ChildEnvironment.built(declaring: [:]),
                                    stdio: stdio)
        } catch {
            thrown = error
        }
        // The child's ends are the caller's to close, and closing them is also
        // what lets the read below reach EOF when there was no child at all.
        try? stdio.input.fileHandleForWriting.close()
        try? stdio.output.fileHandleForWriting.close()
        try? stdio.errors.fileHandleForWriting.close()
        // Waited for rather than raced: a sentinel checked while the impostor
        // was still starting would read absent for the wrong reason.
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

    private var impostorRan: Bool {
        FileManager.default.fileExists(atPath: sentinel.path)
    }

    // MARK: The workspace-capture regression

    @Test(arguments: ["claude", "./claude", "tools/claude", "../claude"])
    func `refuses a non-absolute process image before the workspace is entered`(
        image: String) throws
    {
        let attempt = try attempt(image)

        let refusal = try #require(
            attempt.thrown,
            "the seam handed \(image) to the kernel with the workspace as its cwd")
        #expect(isTheInvariantRefusal(refusal),
                "a named invariant failure, not a kernel errno and not a setup fault: \(refusal)")
        #expect(attempt.pid == nil, "a refusal that still created a child is not a refusal")
        #expect(!impostorRan,
                "the planted executable ran — the guard is after the syscall, not before it")
        #expect(attempt.spoke.isEmpty,
                "something the workspace chose spoke on this dispatch's stdio: \(attempt.spoke)")
    }

    @Test(arguments: ["claude", "", " "])
    func `refuses a non-absolute process image with no directory action at all`(
        image: String) throws
    {
        // The guard is about the PATHNAME and not about the grant. Without a
        // workspace a non-absolute image is resolved against wherever cowork
        // itself happens to be, which is nobody's decision either.
        let attempt = try attempt(image, inTheWorkspace: false)

        let refusal = try #require(attempt.thrown, "\(image) reached the kernel")
        #expect(isTheInvariantRefusal(refusal),
                "a kernel ENOENT is not the invariant being kept: \(refusal)")
        #expect(attempt.pid == nil)
    }

    // MARK: What the guard must NOT cost

    @Test func `starts an absolute executable exactly as before`() throws {
        // The other half, and the one that stops the guard being a way to break
        // every dispatch: an absolute image in a granted workspace still runs.
        let attempt = try attempt("/bin/echo",
                                  arguments: ["CAPABILITY JOURNEY: an absolute image still runs"])

        #expect(attempt.thrown == nil, "an absolute image was refused: \(attempt.thrown as Any)")
        #expect(attempt.pid != nil)
        #expect(attempt.spoke.contains("CAPABILITY JOURNEY: an absolute image still runs"))
    }

    @Test func `stays usable after refusing an invariant violation`() throws {
        // The resident server must survive one bad row. A precondition here
        // would take this whole test process down rather than fail this
        // assertion — which is precisely the difference being pinned.
        let refused = try attempt("claude")
        #expect(refused.thrown != nil)
        #expect(!impostorRan)

        let after = try attempt("/bin/echo", arguments: ["CAPABILITY JOURNEY: still serving"])

        #expect(after.thrown == nil, "the seam stopped working after one refusal")
        #expect(after.spoke.contains("CAPABILITY JOURNEY: still serving"))
    }
}
//: @use-case:end dispatch.launch.the_spawn_seam_refuses_a_non_absolute_process_image

/// A refusal that came from cowork's own invariant rather than from the kernel.
///
/// Asserted by shape because the case does not exist yet and naming it would
/// break the build instead of the behaviour. `couldNotStart` is how a
/// `posix_spawn` that RAN reports its errno, so accepting it here would accept
/// exactly the placement the guard exists to rule out; `couldNotContain` is a
/// file action or attribute call reporting an error number, which says nothing
/// about the process image.
private func isTheInvariantRefusal(_ error: any Error) -> Bool {
    guard let failure = error as? SpawnFailure else { return false }
    if case .couldNotStart = failure { return false }
    if case .couldNotContain = failure { return false }
    return true
}
