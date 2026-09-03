//: @use-case:infra.daemon.a_new_build_waits_for_running_work
import CryptoKit
import Darwin
import Foundation
import Testing

/// The journey for `infra.daemon.a_new_build_waits_for_running_work`, against
/// the real daemon rather than against the rule it keeps.
///
/// The unit suite proves the rule — a retiring daemon may not leave while
/// anything is live — and it proves it with a slot rather than a worker. This
/// proves the whole thing: a real session, a real worker still running, a real
/// session arriving from a different build, and a real process that is still
/// there afterwards and gone once the work is.
///
/// **No second binary is needed and that is the point.** What makes a daemon
/// retire is a session saying it is a different build, and a session says that
/// on the wire. So this test speaks the wire itself: it opens the socket, says
/// who it is with a fingerprint that is not the daemon's, and reads the answer.
@Suite struct ANewBuildWaitsForRunningWorkJourney {

    @Test func aRetiringDaemonStaysUntilTheLastWorkerFinishes() throws {
        let stage = try JourneyStage()
        let heldPids = stage.path("held-worker-pids")
        let environment = try stage.configured(stage.backend(
            "slow", running: try stage.script("slow", """
            #!/bin/sh
            echo $$ >> \(heldPids)
            sleep 30
            """)))
        defer { stopTheDaemon(servingIn: environment) }

        // A session with a worker genuinely running: the pid is on disk, so
        // "live" here is a process rather than a state word.
        let session = try PostedClient(environment: environment, mode: "connect")
        defer { session.stop() }
        session.post(Message.call(id: 1, "dispatch_start", [
            "task": "run for a while", "backend": "slow",
            "workspace": NSNull(), "intent": "Hold the daemon while a build waits"]))
        _ = session.reply(to: 1, within: 20)
        #expect(!processesRecorded(in: heldPids).isEmpty,
                "no worker ever started, so this test would prove nothing")

        let run = daemonRunDirectory(besidesConfigurationAt: environment["COWORK_CONFIG"]!)
        let daemon = try #require(daemonProcess(in: run))

        // A session from a build the daemon is not running.
        let answer = try #require(greeting(atSocketIn: run, fingerprint: "a-different-build",
                                           environment: environment))
        #expect(answer.contains("retiring"),
                "a daemon served a session from another build instead of standing down")

        // AND IT IS STILL THERE, with somebody's worker still going.
        usleep(500_000)
        #expect(kill(daemon, 0) == 0,
                "the daemon left while a worker was still running — installing a binary killed live work")

        // A second session arriving mid-drain is told the same thing rather than
        // being served, which is what lets a drain ever end.
        let during = try #require(greeting(atSocketIn: run, fingerprint: "a-different-build",
                                           environment: environment))
        #expect(during.contains("retiring"))

        // The session holding the work hangs up; its worker goes with it, and
        // the daemon has nothing left to finish.
        session.stop()
        var gone = false
        for _ in 0..<80 where !gone {
            usleep(250_000)
            gone = kill(daemon, 0) != 0
        }
        #expect(gone, "a retired daemon would not go after its last worker had finished")
    }

    /// One line on the wire, in the daemon's own words: who this session is, and
    /// what the daemon says back.
    private func greeting(atSocketIn run: URL, fingerprint: String,
                          environment: [String: String]) -> String? {
        let path = run.appendingPathComponent("cowork.sock").path
        let end = socket(AF_UNIX, SOCK_STREAM, 0)
        guard end >= 0 else { return nil }
        defer { close(end) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let joined = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(end, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard joined == 0 else { return nil }

        let hello: [String: Any] = [
            "processID": Int(getpid()),
            "workingDirectory": FileManager.default.currentDirectoryPath,
            "environment": environment,
            "recordsPath": environment["COWORK_RECORDS"]!,
            "configurationPath": environment["COWORK_CONFIG"]!,
            "fingerprint": fingerprint,
        ]
        guard var line = try? JSONSerialization.data(withJSONObject: hello) else { return nil }
        line.append(UInt8(ascii: "\n"))
        _ = line.withUnsafeBytes { Darwin.write(end, $0.baseAddress, $0.count) }

        var reply = Data()
        var byte: UInt8 = 0
        while reply.count < 1 << 16 {
            let read = Darwin.read(end, &byte, 1)
            if read <= 0 { break }
            if byte == UInt8(ascii: "\n") { break }
            reply.append(byte)
        }
        return String(decoding: reply, as: UTF8.self)
    }
}

/// Which process is serving, out of the pid the daemon writes beside its socket.
func daemonProcess(in run: URL) -> pid_t? {
    for _ in 0..<40 {
        if let text = try? String(contentsOf: run.appendingPathComponent("cowork.pid"),
                                  encoding: .utf8),
           let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return pid
        }
        usleep(250_000)
    }
    return nil
}
//: @use-case:end infra.daemon.a_new_build_waits_for_running_work
