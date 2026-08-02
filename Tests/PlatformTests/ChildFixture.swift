import Darwin
import Foundation

/// The instrument. A child that reports the things a spawn cannot be trusted to have
/// got right — the descriptor table, the signal mask, the signal *dispositions*, and
/// whether its streams actually work — and holds still while the parent looks.
///
/// It is written in C and compiled at test time rather than being a script, and that
/// is not a preference. The previous build's spawn suite nearly shipped worthless
/// because its Python fixture printed `Signals.SIGTERM` where the parser wanted `15`:
/// every parse failed, every observed signal set came out empty, and "the child's
/// mask is empty" went green against a build where no child could hear SIGTERM. A
/// fixture that prints `%d` cannot make that mistake, and a parser that throws on a
/// line it does not recognise cannot hide it a second time.
///
/// It also refuses to die early. The same suite had a stand-in process that exited
/// before the parent could look, so a descriptor it should never have held was
/// released by its holder dying rather than by the spawn being correct. Every mode
/// here that a test needs alive stays alive until the parent kills it.
enum ChildFixture {
    /// Reports first, then does what the mode asks:
    ///
    /// - `exit`    — report and leave.
    /// - `hold`    — report and stay alive until signalled. Nothing it holds is
    ///               released by it dying, because it does not die on its own.
    /// - `holdeof` — report, then block reading the descriptor named in argv[3]
    ///               until EOF. This is a keeper waiting for its dispatch to be
    ///               released: if anybody else holds a write end, EOF never comes.
    /// - `stdio`   — report, and additionally record what read(0), write(1) and
    ///               write(2) actually returned, so a stream lost to EBADF is a fact
    ///               in the report rather than output nobody notices is missing.
    ///
    /// The descriptor table is scanned before anything else in `main` runs, so the
    /// report describes the table the child was *born* with.
    private static let source = #"""
    #include <errno.h>
    #include <fcntl.h>
    #include <signal.h>
    #include <stdarg.h>
    #include <stdio.h>
    #include <stdlib.h>
    #include <string.h>
    #include <sys/stat.h>
    #include <unistd.h>

    extern char **environ;

    #define SCAN_LIMIT 4096
    #define REPORT_CAPACITY (1 << 20)

    static char report[REPORT_CAPACITY];
    static size_t used = 0;

    static void emit(const char *format, ...) {
        va_list arguments;
        va_start(arguments, format);
        int written = vsnprintf(report + used, REPORT_CAPACITY - used, format, arguments);
        va_end(arguments);
        if (written > 0) { used += (size_t)written; }
    }

    int main(int argc, char **argv) {
        if (argc < 3) { return 64; }
        int reportFD = (int)strtol(argv[1], NULL, 10);
        const char *mode = argv[2];

        /* Before anything can open a descriptor of its own. */
        static int fds[SCAN_LIMIT];
        static struct stat info[SCAN_LIMIT];
        static int stated[SCAN_LIMIT];
        int count = 0;
        for (int fd = 0; fd < SCAN_LIMIT; fd++) {
            if (fcntl(fd, F_GETFD) == -1) { continue; }
            stated[count] = (fstat(fd, &info[count]) == 0);
            fds[count] = fd;
            count += 1;
        }

        sigset_t blocked;
        sigemptyset(&blocked);
        sigprocmask(SIG_BLOCK, NULL, &blocked);

        /* Dispositions, read alongside the mask because a mask is only half of
           whether a child can hear anything. `exec` resets a handler to SIG_DFL but
           carries SIG_IGN through untouched, so a parent that ignored a signal — as
           any server must before it can handle SIGTERM on a dispatch source — hands
           every child a deafness the child never asked for and cannot detect. */
        static int ignored[NSIG];
        int ignoredCount = 0;
        for (int signo = 1; signo < NSIG; signo++) {
            struct sigaction disposition;
            if (sigaction(signo, NULL, &disposition) != 0) { continue; }
            if (disposition.sa_handler == SIG_IGN) {
                ignored[ignoredCount] = signo;
                ignoredCount += 1;
            }
        }

        long stdinResult = 0, stdoutResult = 0, stderrResult = 0;
        int stdinError = 0, stdoutError = 0, stderrError = 0;
        int probed = (strcmp(mode, "stdio") == 0);
        static char payload[65536];
        size_t payloadLength = 0;
        if (probed) {
            ssize_t chunk = 0;
            while ((chunk = read(0, payload + payloadLength,
                                 sizeof(payload) - payloadLength)) > 0) {
                payloadLength += (size_t)chunk;
            }
            if (chunk < 0) { stdinResult = -1; stdinError = errno; }
            else { stdinResult = (long)payloadLength; }

            static char line[65600];
            int n = snprintf(line, sizeof(line), "out:%.*s\n", (int)payloadLength, payload);
            stdoutResult = (long)write(1, line, (size_t)n);
            if (stdoutResult < 0) { stdoutError = errno; }
            n = snprintf(line, sizeof(line), "err:%.*s\n", (int)payloadLength, payload);
            stderrResult = (long)write(2, line, (size_t)n);
            if (stderrResult < 0) { stderrError = errno; }
        }

        emit("begin 1\n");
        emit("pid %d\n", (int)getpid());
        emit("scanned %d\n", SCAN_LIMIT);
        emit("args %d\n", argc);
        for (int i = 0; i < argc; i++) { emit("arg %d %s\n", i, argv[i]); }
        int environmentCount = 0;
        for (char **entry = environ; *entry != NULL; entry++) { environmentCount += 1; }
        emit("envs %d\n", environmentCount);
        for (char **entry = environ; *entry != NULL; entry++) { emit("env %s\n", *entry); }
        emit("fds %d\n", count);
        for (int i = 0; i < count; i++) {
            emit("fd %d %llu %llu\n", fds[i],
                 stated[i] ? (unsigned long long)info[i].st_dev : 0ULL,
                 stated[i] ? (unsigned long long)info[i].st_ino : 0ULL);
        }
        int blockedCount = 0;
        for (int signo = 1; signo < NSIG; signo++) {
            if (sigismember(&blocked, signo) == 1) { blockedCount += 1; }
        }
        emit("sigs %d\n", blockedCount);
        for (int signo = 1; signo < NSIG; signo++) {
            if (sigismember(&blocked, signo) == 1) { emit("sig %d\n", signo); }
        }
        emit("igns %d\n", ignoredCount);
        for (int i = 0; i < ignoredCount; i++) { emit("ign %d\n", ignored[i]); }
        if (probed) {
            emit("probe stdin %ld %d\n", stdinResult, stdinError);
            emit("probe stdout %ld %d\n", stdoutResult, stdoutError);
            emit("probe stderr %ld %d\n", stderrResult, stderrError);
        }
        emit("end\n");

        size_t offset = 0;
        while (offset < used) {
            ssize_t written = write(reportFD, report + offset, used - offset);
            if (written <= 0) {
                if (errno == EINTR) { continue; }
                return 70;
            }
            offset += (size_t)written;
        }

        if (strcmp(mode, "hold") == 0) { for (;;) { pause(); } }
        if (strcmp(mode, "holdeof") == 0) {
            if (argc < 4) { return 64; }
            int watched = (int)strtol(argv[3], NULL, 10);
            char scratch[256];
            for (;;) {
                ssize_t got = read(watched, scratch, sizeof(scratch));
                if (got == 0) { return 0; }
                if (got < 0 && errno != EINTR) { return 71; }
            }
        }
        return 0;
    }
    """#

    /// Compiled once per test run. A build failure is carried as a value rather than
    /// trapping, so a test that cannot get its instrument fails saying so instead of
    /// taking the process down with it.
    static let executable: Result<String, FixtureError> = build()

    /// The instrument, and the file name a process running it reports.
    struct AttributableInstrument: Sendable {
        let path: String

        /// Compared by file name rather than by whole path. `proc_pidpath` answers with
        /// the resolved path, and the staging directory lives under a `/var` that is
        /// really `/private/var`, so the two strings differ for a process that is
        /// unmistakably ours. The name carries a UUID, so it is no less unique.
        var name: String { URL(fileURLWithPath: path).lastPathComponent }
    }

    private static func build() -> Result<String, FixtureError> {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cowork-spawn-fixture-\(UUID().uuidString)")
        let sourcePath = directory.appendingPathComponent("child.c")
        let binaryPath = directory.appendingPathComponent("child")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try source.write(to: sourcePath, atomically: true, encoding: .utf8)
        } catch {
            return .failure(.buildFailed("could not stage the fixture source: \(error)"))
        }
        rememberToRemove(directory.path)

        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/cc")
        compiler.arguments = ["-O0", "-Wall", "-Werror", "-o", binaryPath.path, sourcePath.path]
        let diagnostics = Pipe()
        compiler.standardError = diagnostics
        compiler.standardOutput = diagnostics
        do {
            try compiler.run()
        } catch {
            return .failure(.buildFailed("could not run /usr/bin/cc: \(error)"))
        }
        let text = String(decoding: diagnostics.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        compiler.waitUntilExit()
        guard compiler.terminationStatus == 0 else {
            return .failure(.buildFailed("cc exited \(compiler.terminationStatus):\n\(text)"))
        }
        return .success(binaryPath.path)
    }

    /// The same instrument again, under a name nothing else in this process runs.
    ///
    /// `EmbeddedNULTests` reads an absence out of this process's child table — the
    /// refused spawn made no process — and that table is shared with sibling suites
    /// spawning the ordinary fixture hundreds of times a second. A name of one's own is
    /// what turns "a child appeared" into "*this call* made one".
    ///
    /// Minted per caller rather than shared, and that is the second version of this: a
    /// single copy shared across the target was measured colliding with itself, because
    /// suites run in parallel and the calibration test holds a child of that image alive
    /// for as long as it takes to look at it. Every case that reads the table by name
    /// therefore owns the name it reads.
    ///
    /// A copy rather than a symlink or a hard link, because `proc_pidpath` answers with
    /// the path the process was executed from, and a link would let the ordinary
    /// fixture's children answer to this name too.
    static func attributableCopy() throws -> AttributableInstrument {
        // Beside the original, so the same cleanup covers both.
        let original = try path()
        let copy = URL(fileURLWithPath: original)
            .deletingLastPathComponent()
            .appendingPathComponent("cowork-attributable-\(UUID().uuidString)")
        do {
            try FileManager.default.copyItem(atPath: original, toPath: copy.path)
        } catch {
            throw FixtureError.buildFailed("could not copy the fixture under its own name: \(error)")
        }
        return AttributableInstrument(path: copy.path)
    }

    /// Arranges for the staged directory to be removed when the test process exits.
    ///
    /// It cannot go any earlier: the compiled instrument is what every suite in this
    /// target runs, for the whole run. Three separate verifications of this package
    /// found `cowork-spawn-fixture-*` directories piled up in the temporary directory,
    /// one of them older than the session that found it, because this fixture staged a
    /// fresh one per run and removed none of them.
    ///
    /// Its own directory only, and deliberately not a sweep of the siblings it finds
    /// beside it. One of those may belong to a test process running right now — two
    /// checkouts, or an editor and a terminal — and deleting the binary out from under
    /// it would turn somebody else's run red for a reason they could not possibly find.
    /// Leftovers from a crashed run are a smaller problem than that.
    private static func rememberToRemove(_ directory: String) {
        stagedFixtureDirectory = directory
        _ = atexit {
            if let staged = stagedFixtureDirectory {
                try? FileManager.default.removeItem(atPath: staged)
            }
        }
    }

    static func path() throws -> String { try executable.get() }
}

/// Where the fixture was staged, put somewhere the handler above can reach it.
///
/// A C function pointer captures nothing, so this cannot be a local. It is written
/// once, inside the lazy initialiser of `ChildFixture.executable`, before the handler
/// that reads it is registered, and read once, after every test has finished — so the
/// absence of a lock here is a fact about when it is touched rather than an oversight.
private nonisolated(unsafe) var stagedFixtureDirectory: String?

enum FixtureError: Error, CustomStringConvertible {
    case buildFailed(String)
    case malformedReport(String)
    case timedOut(String)
    case systemCallFailed(String, errno: Int32)

    var description: String {
        switch self {
        case .buildFailed(let why): "the fixture could not be built: \(why)"
        case .malformedReport(let why): "the child's report could not be read: \(why)"
        case .timedOut(let why): "timed out: \(why)"
        case .systemCallFailed(let call, let code):
            "\(call) failed: \(String(cString: strerror(code))) (\(code))"
        }
    }
}

/// What the child said about itself.
///
/// Parsed strictly. Every line must be one this knows, every counted section must
/// contain exactly the number of entries it announced, and the terminating `end`
/// must be present. A partial read or a format drift therefore throws, where the
/// previous build's parser quietly produced an empty set — which every assertion of
/// the form "the child holds nothing extra" is delighted to accept.
struct ChildReport: Sendable {
    struct DescriptorIdentity: Sendable, Hashable {
        let device: UInt64
        let inode: UInt64
    }

    struct Probe: Sendable, Hashable {
        let result: Int
        let errorNumber: Int32
    }

    let processIdentifier: pid_t
    let scannedLimit: CInt
    let arguments: [String]
    let environment: Set<String>
    let descriptors: [CInt: DescriptorIdentity]
    let blockedSignals: Set<CInt>
    /// The signals whose disposition is `SIG_IGN` in the child. Blocked and ignored
    /// are two different deafnesses and a spawn can close one door while leaving the
    /// other open, so the report names them separately.
    let ignoredSignals: Set<CInt>
    let probes: [String: Probe]

    var openDescriptors: Set<CInt> { Set(descriptors.keys) }

    var identities: Set<DescriptorIdentity> { Set(descriptors.values) }

    static func parse(_ text: String) throws -> ChildReport {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        while lines.last == "" { lines.removeLast() }
        guard lines.first == "begin 1" else {
            throw FixtureError.malformedReport(
                "expected a 'begin 1' header, found \(lines.first.map { "'\($0)'" } ?? "nothing")")
        }
        guard lines.last == "end" else {
            throw FixtureError.malformedReport(
                "the report is truncated — no 'end' line. Read \(lines.count) lines.")
        }

        var pid: pid_t?
        var scanned: CInt?
        var arguments: [String] = []
        var environment: Set<String> = []
        var descriptors: [CInt: DescriptorIdentity] = [:]
        var blocked: Set<CInt> = []
        var ignored: Set<CInt> = []
        var probes: [String: Probe] = [:]
        var expected: [String: Int] = [:]
        var seen: [String: Int] = [:]

        for line in lines.dropFirst().dropLast() {
            let fields = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
                .map(String.init)
            switch fields.first {
            case "pid":
                pid = pid_t(fields[1])
            case "scanned":
                scanned = CInt(fields[1])
            case "args", "envs", "fds", "sigs", "igns":
                expected[fields[0]] = Int(fields[1])
            case "arg":
                seen["args", default: 0] += 1
                arguments.append(fields.count > 2 ? fields[2] : "")
            case "env":
                seen["envs", default: 0] += 1
                environment.insert(fields.dropFirst().joined(separator: " "))
            case "fd":
                seen["fds", default: 0] += 1
                let parts = line.split(separator: " ").map(String.init)
                guard parts.count == 4,
                      let number = CInt(parts[1]),
                      let device = UInt64(parts[2]),
                      let inode = UInt64(parts[3]) else {
                    throw FixtureError.malformedReport("unreadable descriptor line '\(line)'")
                }
                descriptors[number] = DescriptorIdentity(device: device, inode: inode)
            case "sig":
                seen["sigs", default: 0] += 1
                guard let number = CInt(fields[1]) else {
                    throw FixtureError.malformedReport("unreadable signal line '\(line)'")
                }
                blocked.insert(number)
            case "ign":
                seen["igns", default: 0] += 1
                guard let number = CInt(fields[1]) else {
                    throw FixtureError.malformedReport("unreadable disposition line '\(line)'")
                }
                ignored.insert(number)
            case "probe":
                let parts = line.split(separator: " ").map(String.init)
                guard parts.count == 4, let result = Int(parts[2]), let code = CInt(parts[3]) else {
                    throw FixtureError.malformedReport("unreadable probe line '\(line)'")
                }
                probes[parts[1]] = Probe(result: result, errorNumber: code)
            default:
                throw FixtureError.malformedReport(
                    "unknown line '\(line)'. Refusing to skip it: a parser that shrugs at a "
                    + "line it does not understand reports an empty observation, and an empty "
                    + "observation passes every test that asks whether the child held anything extra.")
            }
        }

        for section in ["args", "envs", "fds", "sigs", "igns"] {
            guard let announced = expected[section] else {
                throw FixtureError.malformedReport("the report never announced its '\(section)' count")
            }
            let counted = seen[section] ?? 0
            guard announced == counted else {
                throw FixtureError.malformedReport(
                    "the child announced \(announced) '\(section)' entries and wrote \(counted)")
            }
        }
        guard let pid, let scanned else {
            throw FixtureError.malformedReport("the report carries no pid or no scan limit")
        }
        return ChildReport(processIdentifier: pid, scannedLimit: scanned, arguments: arguments,
                           environment: environment, descriptors: descriptors,
                           blockedSignals: blocked, ignoredSignals: ignored, probes: probes)
    }
}

/// A pipe made with `pipe(2)` and nothing else, which owns the two numbers it holds.
///
/// Deliberately not `Foundation.Pipe`, and deliberately not `O_CLOEXEC`. Both would
/// give descriptors that decline to travel on their own, and a leak test whose
/// descriptors cannot leak passes against every implementation ever written.
///
/// It closes each end at most once, and that is not tidiness. Several tests here
/// close one end early — to give a child EOF, or to leave a reader with nobody
/// writing — and then close everything again in cleanup. Closing a number twice is
/// harmless only while nothing else in the process has claimed it in between, and
/// `StagingWindowTests` keeps a spawn loop running that claims freed numbers within
/// microseconds. Measured while this was still a value type with a
/// close-if-it-looks-open cleanup: the calibration suite's report pipe closed
/// underneath it by an unrelated test's cleanup, surfacing as `EBADF` from `read(2)`
/// in a test that had touched neither end. A descriptor number is a name the kernel
/// re-issues, so only its owner may close it, and only once.
final class RawPipe {
    let readEnd: CInt
    let writeEnd: CInt
    private var stillOpen: Set<CInt>

    init() throws {
        var ends: [CInt] = [-1, -1]
        guard pipe(&ends) == 0 else {
            throw FixtureError.systemCallFailed("pipe(2)", errno: errno)
        }
        readEnd = ends[0]
        writeEnd = ends[1]
        stillOpen = [ends[0], ends[1]]
    }

    func closeReadEnd() { closeOnce(readEnd) }

    func closeWriteEnd() { closeOnce(writeEnd) }

    func closeBothEnds() {
        closeOnce(readEnd)
        closeOnce(writeEnd)
    }

    private func closeOnce(_ descriptor: CInt) {
        guard stillOpen.remove(descriptor) != nil else { return }
        close(descriptor)
    }
}

// `closeIfOpen` used to live here, and it is deliberately gone. "Close this number if
// something is open on it" is not a question an owner ever needs to ask, and it is the
// wrong answer for everybody else: the number a caller no longer owns is exactly the
// number the kernel has re-issued to somebody who does. `RawPipe` above closes each
// end once, which is the only version of the idea that is safe.

/// Marks a descriptor close-on-exec, and refuses to continue unless the flag took.
///
/// Read back rather than assumed. The whole subject of the staging-window test is
/// whether a flag the parent set survives being handled by `spawn`, and a test that
/// silently failed to set it in the first place would observe an absence it had
/// arranged itself — the same shape of blindness as a parser that shrugs.
func markCloseOnExec(_ descriptor: CInt) throws {
    guard fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0 else {
        throw FixtureError.systemCallFailed("fcntl(F_SETFD, FD_CLOEXEC) on \(descriptor)", errno: errno)
    }
    let flags = fcntl(descriptor, F_GETFD)
    guard flags >= 0, (flags & FD_CLOEXEC) != 0 else {
        throw FixtureError.systemCallFailed(
            "descriptor \(descriptor) reads back \(flags) and is not close-on-exec after being "
            + "marked, so nothing downstream is a measurement of close-on-exec", errno: errno)
    }
}

/// The identity of whatever a descriptor refers to, as the child would see it.
///
/// The number a descriptor happens to have proves nothing on its own: a leaked
/// handle can land on a different number in the child and a number-only check will
/// call that clean. Comparing device and inode is what makes "this is the same open
/// file" a question the test can actually answer.
func identity(of descriptor: CInt) throws -> ChildReport.DescriptorIdentity {
    var status = stat()
    guard fstat(descriptor, &status) == 0 else {
        throw FixtureError.systemCallFailed("fstat(2)", errno: errno)
    }
    return ChildReport.DescriptorIdentity(device: UInt64(status.st_dev), inode: UInt64(status.st_ino))
}

/// Reads a report from `descriptor` until the child's `end` line arrives.
///
/// Stops on the marker rather than on EOF, because the modes that matter most are
/// the ones where the child is still alive and still holding its end of this pipe.
/// Waiting for EOF there would wait forever, and a test that hangs teaches nobody
/// anything.
func readReport(from descriptor: CInt, within seconds: Double = 5) throws -> ChildReport {
    var collected = Data()
    let deadline = Date().addingTimeInterval(seconds)
    while true {
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0 else {
            throw FixtureError.timedOut(
                "the child never finished its report. Read \(collected.count) bytes: "
                + "'\(String(decoding: collected, as: UTF8.self))'")
        }
        var waiting = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
        let ready = poll(&waiting, 1, CInt(remaining * 1000))
        if ready < 0 {
            if errno == EINTR { continue }
            throw FixtureError.systemCallFailed("poll(2)", errno: errno)
        }
        if ready == 0 { continue }
        var buffer = [UInt8](repeating: 0, count: 65536)
        let got = read(descriptor, &buffer, buffer.count)
        if got < 0 {
            if errno == EINTR { continue }
            throw FixtureError.systemCallFailed("read(2)", errno: errno)
        }
        if got == 0 {
            throw FixtureError.malformedReport(
                "the pipe reached EOF before the report ended. Read \(collected.count) bytes: "
                + "'\(String(decoding: collected, as: UTF8.self))'")
        }
        collected.append(contentsOf: buffer[0..<got])
        let text = String(decoding: collected, as: UTF8.self)
        if text.hasSuffix("\nend\n") { return try ChildReport.parse(text) }
    }
}

/// Drains a descriptor to EOF. Only safe once the writing child is gone.
func readToEndOfFile(_ descriptor: CInt, within seconds: Double = 5) throws -> String {
    var collected = Data()
    let deadline = Date().addingTimeInterval(seconds)
    while true {
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0 else {
            throw FixtureError.timedOut("no EOF after \(seconds)s on descriptor \(descriptor)")
        }
        var waiting = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
        let ready = poll(&waiting, 1, CInt(remaining * 1000))
        if ready <= 0 { if ready == 0 { continue }; if errno == EINTR { continue }
            throw FixtureError.systemCallFailed("poll(2)", errno: errno) }
        var buffer = [UInt8](repeating: 0, count: 65536)
        let got = read(descriptor, &buffer, buffer.count)
        if got < 0 { if errno == EINTR { continue }
            throw FixtureError.systemCallFailed("read(2)", errno: errno) }
        if got == 0 { return String(decoding: collected, as: UTF8.self) }
        collected.append(contentsOf: buffer[0..<got])
    }
}

/// How a child ended, in the only terms the parent can observe.
enum ChildEnding: Equatable, CustomStringConvertible {
    case exited(CInt)
    case killed(by: CInt)

    var description: String {
        switch self {
        case .exited(let code): "exit \(code)"
        case .killed(let signal): "killed by signal \(signal)"
        }
    }
}

/// True while the process exists and has not yet been reaped by us.
func isAlive(_ pid: pid_t) -> Bool {
    kill(pid, 0) == 0 || errno == EPERM
}

/// Reaps one specific child.
///
/// Never `waitpid(-1, …)`: the whole suite runs in one process alongside targets
/// that spawn children of their own, and a wildcard wait steals somebody else's
/// exit status.
@discardableResult
func waitForEnding(of pid: pid_t, within seconds: Double = 5) throws -> ChildEnding {
    let deadline = Date().addingTimeInterval(seconds)
    while true {
        var status: CInt = 0
        let result = waitpid(pid, &status, WNOHANG)
        if result == pid {
            if (status & 0x7f) == 0 { return .exited((status >> 8) & 0xff) }
            return .killed(by: status & 0x7f)
        }
        if result < 0 {
            throw FixtureError.systemCallFailed("waitpid(2) for \(pid)", errno: errno)
        }
        guard Date() < deadline else {
            throw FixtureError.timedOut("child \(pid) was still running after \(seconds)s")
        }
        usleep(2000)
    }
}

/// How the child ended if it ended inside `seconds`, and `nil` if it was still
/// running when the window closed.
///
/// This is a supervisor's grace window, phrased the way a supervisor experiences it.
/// `waitForEnding` throws on a timeout, which is right when a child is expected to
/// go, but a test whose whole subject is *whether the polite signal is heard* must be
/// able to say "it was not" as a failed expectation carrying both endings. An error
/// thrown out of the middle of a test says only that something did not finish, and
/// the reader is left to work out which of the two doors onto ledger A10 was open.
///
/// A `waitpid` failure reads as `nil` as well. The only way one can happen here is
/// that somebody else reaped this child, and a test that cannot see its own child's
/// ending should fail rather than invent one.
func endingIfItEnds(of pid: pid_t, within seconds: Double) -> ChildEnding? {
    let deadline = Date().addingTimeInterval(seconds)
    while true {
        var status: CInt = 0
        let result = waitpid(pid, &status, WNOHANG)
        if result == pid {
            if (status & 0x7f) == 0 { return .exited((status >> 8) & 0xff) }
            return .killed(by: status & 0x7f)
        }
        if result < 0 { return nil }
        guard Date() < deadline else { return nil }
        usleep(2000)
    }
}

/// Every process this one is the parent of, including any that has already exited and
/// has not yet been reaped.
///
/// The obvious way to ask "did that call make a process?" is `waitpid(-1, WNOHANG)`
/// and a check for `ECHILD`, and it is the wrong way here for two reasons. This whole
/// target runs in one process alongside suites that spawn hundreds of children a
/// second, so a wildcard wait steals somebody else's exit status — the hazard
/// `waitForEnding` already refuses — and its answer is "somebody in this process has an
/// unreaped child", which is true all run long and says nothing about the one call
/// under test. Asking the kernel for the table takes nothing from anybody, sees zombies
/// as well as the living, and can be narrowed to a single image.
func childProcesses() throws -> [pid_t] {
    // A first call with no buffer answers with an upper bound over the whole process
    // table, which is ample, but the loop is what makes truncation impossible rather
    // than unlikely: a buffer exactly full comes back full with no indication that
    // anything was dropped, and a census that silently drops the one process it was
    // looking for is the blindness this fixture exists to refuse.
    var capacity = max(Int(proc_listchildpids(getpid(), nil, 0)), 64)
    for _ in 0..<8 {
        var identifiers = [pid_t](repeating: 0, count: capacity)
        let counted = Int(identifiers.withUnsafeMutableBufferPointer {
            proc_listchildpids(getpid(), $0.baseAddress, CInt($0.count * MemoryLayout<pid_t>.size))
        })
        if counted <= 0 { return [] }
        if counted < capacity { return identifiers.prefix(counted).filter { $0 > 0 } }
        capacity *= 2
    }
    throw FixtureError.systemCallFailed(
        "proc_listchildpids kept filling a buffer of \(capacity) entries, so the child table "
        + "cannot be read without truncating it", errno: errno)
}

/// The children above, narrowed to the ones running an image with this file name.
///
/// Attribution is the entire point. An unfiltered census answers "is anything running
/// under us", which sibling suites make true continuously; this answers "is anything
/// running the image only one test ever names", which is a question about one spawn.
///
/// A child that has already exited cannot be attributed — `proc_pidpath` on a zombie
/// returns nothing — and so is not counted here. That is sound for what this is used
/// for and only for that: every would-be child in `EmbeddedNULTests` is spawned in
/// `hold` mode and never exits on its own, and the report channel those tests read is
/// the second, independent detector for anything that did manage to run and go.
func childProcesses(runningImageNamed name: String) throws -> [pid_t] {
    try childProcesses().filter { identifier in
        var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(identifier, &path, UInt32(path.count))
        guard length > 0 else { return false }
        let resolved = String(decoding: path.prefix(Int(length)), as: UTF8.self)
        return URL(fileURLWithPath: resolved).lastPathComponent == name
    }
}

/// Kill and reap, whatever state the child is in. Used from `defer` so a failing
/// assertion cannot leave a process behind.
func killAndReap(_ pid: pid_t) {
    kill(pid, SIGKILL)
    var status: CInt = 0
    _ = waitpid(pid, &status, 0)
}

/// Runs `body` on a thread that has every maskable signal blocked, and proves the
/// blocking took effect before letting `body` run.
///
/// Ledger A10 is about the mask a child inherits from *the spawning thread*, and the
/// original defect was found because libdispatch's pool happens to block SIGTERM.
/// A test that relied on that would stop testing anything the day a runtime changed
/// its mind, and would do so silently — it would still be green. Blocking here, and
/// refusing to continue unless the block is real, is what keeps the test honest.
private final class ThreadOutcome<Value>: @unchecked Sendable {
    var value: Result<Value, Error>?
}

/// One at a time, please.
///
/// A signal mask is per-thread but a *disposition* is per-process, and both helpers
/// below arrange a signal state that any child spawned anywhere in this process will
/// inherit. Two suites doing that at once produce a child born under a signal state
/// neither test asked for — a red that means nothing, or worse, a green that does
/// not. Every experiment that touches this process's signal state takes this lock,
/// so the state a spawn inherits belongs to exactly one test at a time.
///
/// Recursive because one test legitimately arranges both at once: blocked and ignored
/// are different deafnesses, and showing that the report tells them apart means
/// arranging a signal that is blocked but not ignored beside one that is both.
private let signalExperiment = NSRecursiveLock()

func withEveryMaskableSignalBlockedOnThisThread<Value: Sendable>(
    _ body: @escaping @Sendable () throws -> Value
) throws -> Value {
    signalExperiment.lock()
    defer { signalExperiment.unlock() }
    let outcome = ThreadOutcome<Value>()
    let finished = DispatchSemaphore(value: 0)

    let thread = Thread {
        defer { finished.signal() }
        outcome.value = Result {
            var everything = sigset_t()
            sigfillset(&everything)
            var previous = sigset_t()
            guard pthread_sigmask(SIG_SETMASK, &everything, &previous) == 0 else {
                throw FixtureError.systemCallFailed("pthread_sigmask(2)", errno: errno)
            }
            defer { pthread_sigmask(SIG_SETMASK, &previous, nil) }

            var effective = sigset_t()
            pthread_sigmask(SIG_BLOCK, nil, &effective)
            guard sigismember(&effective, SIGTERM) == 1, sigismember(&effective, SIGINT) == 1 else {
                throw FixtureError.systemCallFailed(
                    "pthread_sigmask did not take: SIGTERM is not blocked on the spawning thread, "
                    + "so this test would prove nothing about an inherited mask", errno: 0)
            }
            return try body()
        }
    }
    thread.stackSize = 1 << 20
    thread.start()
    finished.wait()

    guard let value = outcome.value else {
        throw FixtureError.timedOut("the spawning thread produced no outcome at all")
    }
    return try value.get()
}

/// Runs `body` while this process genuinely sets `number` to `SIG_IGN`, proves the
/// ignore took effect first, and puts the previous disposition back afterwards.
///
/// This is not a contrived arrangement, it is the only arrangement. A Swift server
/// that wants to shut down gracefully must ignore SIGTERM before it can observe it,
/// because `DispatchSource.makeSignalSource` watches a signal whose default action
/// would already have killed the process:
///
///     signal(SIGTERM, SIG_IGN)
///     let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
///
/// so cowork's own correct shutdown code is the parent every worker is spawned from.
/// The same is true of ledger A4's standard defence, `signal(SIGPIPE, SIG_IGN)`.
///
/// Set here rather than read from whatever the runtime happens to have arranged: an
/// ambient ignore would make the test measure the runtime's mood, and the day that
/// mood changed the test would stop measuring anything while staying green — exactly
/// the failure the mask helper above exists to avoid.
func withSignalIgnoredByThisProcess<Value>(_ number: CInt, _ body: () throws -> Value) throws -> Value {
    signalExperiment.lock()
    defer { signalExperiment.unlock() }

    var wanted = sigaction()
    wanted.__sigaction_u.__sa_handler = SIG_IGN
    sigemptyset(&wanted.sa_mask)
    wanted.sa_flags = 0
    var previous = sigaction()
    guard sigaction(number, &wanted, &previous) == 0 else {
        throw FixtureError.systemCallFailed("sigaction(2) setting signal \(number) to SIG_IGN", errno: errno)
    }
    defer { sigaction(number, &previous, nil) }

    var effective = sigaction()
    guard sigaction(number, nil, &effective) == 0 else {
        throw FixtureError.systemCallFailed("sigaction(2) reading back signal \(number)", errno: errno)
    }
    guard isIgnore(effective.__sigaction_u.__sa_handler) else {
        throw FixtureError.systemCallFailed(
            "sigaction did not take: signal \(number) is not ignored in this process, so this "
            + "test would prove nothing about a disposition crossing exec", errno: 0)
    }
    return try body()
}

/// `SIG_IGN` is a sentinel pointer, and Swift will not compare two C function
/// pointers for us. Its bit pattern is the whole of its meaning.
private func isIgnore(_ handler: (@convention(c) (CInt) -> Void)?) -> Bool {
    unsafeBitCast(handler, to: UInt.self) == unsafeBitCast(SIG_IGN, to: UInt.self)
}
