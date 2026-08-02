import Darwin
import Foundation
import Testing

import Platform

/// What a spawn does to everybody else while it is running.
///
/// Every other test of this primitive looks at the child it produced. This one looks
/// at the process the child was produced *in*, because the defect it pins is not
/// visible from any child of the spawn that causes it.
///
/// To make a swapped declaration correct by construction, `spawn` copies every
/// declared handle above the highest number the declaration asks for and dup2s only
/// from those copies. The copies are made with `fcntl(F_DUPFD)`, and **`F_DUPFD`
/// clears `FD_CLOEXEC` on the copy** — the flag is a property of the descriptor, not
/// of the open file, and a fresh descriptor is born without it. So for the length of
/// one spawn the process holds unmarked duplicates of handles their owner had
/// explicitly marked close-on-exec.
///
/// Nothing born from that spawn can tell. `POSIX_SPAWN_CLOEXEC_DEFAULT` never
/// consults the flag: it closes everything the file actions did not name, marked or
/// not. The exposure is to *anybody else who execs during the window*, and a station
/// full of concurrent dispatches is exactly a process where somebody else is always
/// execing. Measured on this primitive: 47 of 400 ordinary `posix_spawn`s issued on
/// another thread were born holding a descriptor the parent had marked close-on-exec.
/// Foundation's `Process` was immune (0 of 250) because it sets the flag on its own
/// handles and closes what it opens — which is precisely why the leak survived
/// review: the exposed paths are the C-level fork/exec paths, and those are cowork's.
///
/// `F_DUPFD_CLOEXEC` is the same call with the copy born marked, and it makes the
/// comment at the staging loop true rather than aspirational.
///
/// Serialised so that whatever is added here later never runs alongside the spawn
/// loop below. A sibling test reasoning about which children are alive, or about which
/// descriptor numbers are free, while several hundred spawns a second happen underneath
/// it is a test whose failures mean nothing.
@Suite("a spawn in flight does not widen anybody else's inheritance", .serialized)
struct StagingWindowTests {
    /// How many ordinary spawns are issued while the staging loop runs.
    ///
    /// The window is not a needle to thread. It is open for the whole of
    /// `posix_spawn`, which is nearly the whole of what a spawn costs, so an unrelated
    /// exec landing anywhere in it inherits the copies. Measured here over 145 runs:
    /// between 43 and 59 of every 60 witnesses were born holding the marked file, and
    /// the rate went *up* under an eight-core load rather than down. Sixty is
    /// therefore far more than is needed — one witness would fail nine runs in ten —
    /// and the surplus buys a red that survives a machine where the two threads
    /// interleave badly.
    static let witnessCount = 60

    @Test("a descriptor the parent marked close-on-exec never reaches a child spawned by unrelated code while a spawn is in flight")
    func aCloseOnExecDescriptorNeverEscapesTheStagingWindow() throws {
        let fixture = try ChildFixture.path()

        // The handle whose owner said, in the only way the system offers, that no
        // exec anywhere in this process may carry it. A real file rather than a pipe
        // so it has a device and inode to be recognised by wherever it lands.
        let secret = try temporaryFile()
        defer { close(secret.descriptor); try? FileManager.default.removeItem(atPath: secret.path) }
        try markCloseOnExec(secret.descriptor)
        let secretIdentity = try identity(of: secret.descriptor)

        // The foil. Identical in every respect except the flag, and never declared to
        // any spawn. Every witness below must be born holding it. Without that, an
        // absence of the secret is satisfied by a witness that inherited nothing at
        // all — a child that could not have seen the leak is not evidence that there
        // was none, and that is exactly how the previous build's leak test went green.
        let decoy = try temporaryFile()
        defer { close(decoy.descriptor); try? FileManager.default.removeItem(atPath: decoy.path) }
        let decoyIdentity = try identity(of: decoy.descriptor)

        // The witnesses below carry no file actions at all — the plainest spawn there
        // is, and the child is simply told the number its report channel already has.
        // A dup2 onto a fixed number is the measurement destroying its own evidence:
        // it replaces whatever the parent had there, and what the parent has there,
        // often, is the leaked copy. Measured with the channel nailed to a number the
        // staging loop hands its copies to: witnesses that had inherited the leak and
        // then overwritten it, and a rate that fell with no change in the defect.
        let quiet = try RawPipe()
        defer { quiet.closeBothEnds() }
        let bystander = try spawnUncontained(
            executable: fixture, arguments: ["\(quiet.writeEnd)", "exit"], fileActions: [:])
        defer { killAndReap(bystander) }
        let bystanderFacts = try readReport(from: quiet.readEnd)
        #expect(!bystanderFacts.identities.contains(secretIdentity),
                """
                the close-on-exec mark does not work here at all: an ordinary spawn inherited \
                the marked file with no cowork spawn anywhere near it. Everything below would \
                then be measuring the flag rather than the staging window.
                """)
        #expect(bystanderFacts.identities.contains(decoyIdentity),
                """
                the unmarked foil did not travel either, so this witness inherits nothing and \
                the absence above says nothing about close-on-exec.
                """)
        try waitForEnding(of: bystander)

        // The dispatch side. A worker declaring its report channel and the workspace
        // handle its dispatch owns — two descriptors, which is fewer than anything
        // cowork actually issues, so the window is not widened for the test's
        // convenience. It is as wide as one ordinary spawn makes it. The report goes
        // to /dev/null because nobody here reads it: this loop exists to be in flight,
        // not to be observed.
        let sink = open("/dev/null", O_WRONLY)
        guard sink >= 0 else {
            throw FixtureError.systemCallFailed("open(2) on /dev/null", errno: errno)
        }
        defer { close(sink) }

        let loop = StagingLoop()
        let thread = Thread {
            loop.run {
                try ChildProcess.spawn(
                    executable: fixture,
                    arguments: ["3", "exit"],
                    environment: [:],
                    descriptors: InheritedDescriptors(
                        standardInput: .closed, standardOutput: .closed, standardError: .closed,
                        additional: [3: sink, 4: secret.descriptor])).processIdentifier
            }
        }
        thread.stackSize = 1 << 20
        thread.start()
        defer { loop.stopAndReap() }

        // The observing side, run on this thread: ordinary `posix_spawn`s that know
        // nothing about cowork's staging and never asked for the secret.
        var witnessesHoldingTheSecret = 0
        var witnessesBlindToTheDecoy = 0
        for _ in 0..<Self.witnessCount {
            let channel = try RawPipe()
            let witness = try spawnUncontained(
                executable: fixture, arguments: ["\(channel.writeEnd)", "exit"], fileActions: [:])
            let facts = try readReport(from: channel.readEnd)
            try waitForEnding(of: witness)
            channel.closeBothEnds()

            if facts.identities.contains(secretIdentity) { witnessesHoldingTheSecret += 1 }
            if !facts.identities.contains(decoyIdentity) { witnessesBlindToTheDecoy += 1 }
        }
        let spawnsAlongside = loop.completedCount
        loop.stopAndReap()

        #expect(loop.failure == nil, "the staging loop could not spawn: \(loop.failure ?? "")")
        #expect(spawnsAlongside > 0,
                """
                no cowork spawn ever completed while the witnesses were running, so no staging \
                window was ever open and the witnesses had nothing to catch.
                """)
        #expect(witnessesBlindToTheDecoy == 0,
                """
                \(witnessesBlindToTheDecoy) of \(Self.witnessCount) witnesses did not inherit the \
                unmarked foil, so their reports cannot be read as evidence that the marked file \
                stayed home.
                """)
        #expect(witnessesHoldingTheSecret == 0,
                """
                \(witnessesHoldingTheSecret) of \(Self.witnessCount) ordinary spawns, issued by \
                code that never asked for it, were born holding a descriptor this process had \
                explicitly marked close-on-exec — while \(spawnsAlongside) cowork spawns ran \
                alongside them.

                `spawn` stages every declared handle with `fcntl(F_DUPFD)`, and F_DUPFD clears \
                FD_CLOEXEC on the copy. For the length of each spawn the process holds unmarked \
                duplicates of handles their owner told the system no exec may carry, and any \
                fork/exec on another thread inherits them. The children of *this* spawn are \
                unaffected — CLOEXEC_DEFAULT never reads the flag — which is why the comment at \
                the staging loop says the copies keep their close-on-exec and why nobody noticed \
                that they do not. `F_DUPFD_CLOEXEC` is the same call with the copy born marked.
                """)
    }
}

/// A background thread that keeps a spawn in flight.
///
/// Its children are reaped as they go rather than at the end: a loop that leaves
/// hundreds of zombies behind changes the conditions of the experiment it is running,
/// and a test that ends with processes still in the table is a test that has to be
/// cleaned up after by hand.
private final class StagingLoop: @unchecked Sendable {
    private let lock = NSLock()
    private let finished = DispatchSemaphore(value: 0)
    private var stopping = false
    private var stopped = false
    private var completed = 0
    private var reported: String?
    /// Touched only by the loop thread until the loop has finished, and only by the
    /// stopping thread afterwards. The semaphore is the handover.
    private var pending: [pid_t] = []

    var completedCount: Int {
        lock.lock(); defer { lock.unlock() }
        return completed
    }

    var failure: String? {
        lock.lock(); defer { lock.unlock() }
        return reported
    }

    func run(_ spawn: () throws -> pid_t) {
        defer { finished.signal() }
        while true {
            lock.lock()
            let done = stopping
            lock.unlock()
            if done { return }

            do {
                let identifier = try spawn()
                pending.append(identifier)
                lock.lock()
                completed += 1
                lock.unlock()
            } catch {
                lock.lock()
                reported = "\(error)"
                lock.unlock()
                return
            }
            reapWhatHasEnded()
        }
    }

    /// Non-blocking on purpose. Waiting here for each child to die would spend most
    /// of the loop's time outside the staging window, and that window is the one
    /// interval this test needs to be open when somebody else execs.
    private func reapWhatHasEnded() {
        pending.removeAll { identifier in
            var status: CInt = 0
            return waitpid(identifier, &status, WNOHANG) == identifier
        }
    }

    /// Stops the loop, waits for it to actually stop, and only then reaps — so no
    /// child can be born after the list of children to clean up has been read.
    ///
    /// Idempotent: the test calls it on the ordinary path and `defer` calls it again
    /// after an expectation has thrown.
    func stopAndReap() {
        lock.lock()
        let alreadyStopped = stopped
        stopping = true
        stopped = true
        lock.unlock()
        if alreadyStopped { return }
        // Timed rather than indefinite. If the loop thread were somehow never to
        // finish, a test that hangs forever teaches nobody anything, and the children
        // it has already produced are still better reaped late than never.
        _ = finished.wait(timeout: .now() + 10)
        for identifier in pending { killAndReap(identifier) }
        pending = []
    }
}
