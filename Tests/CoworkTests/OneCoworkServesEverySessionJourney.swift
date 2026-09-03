//: @use-case:infra.daemon.one_cowork_serves_every_session
import CryptoKit
import Darwin
import Foundation
import Testing

/// The journey for `infra.daemon.one_cowork_serves_every_session`.
///
/// **The complaint this answers, measured on 2026-09-03.** Seven cowork servers
/// were running on one machine, one per session, each holding the binary and the
/// configuration it started with. A fix installed at 15:57 reached none of them.
/// A configuration change reached none of them. One session's `dispatch_reply`
/// was refused for hours because its server was still holding a snapshot taken
/// at 02:08. Every session was an island.
///
/// So there is one cowork now, and the sessions attach to it. What must survive
/// that is the thing these journeys are about: a record has to say WHICH SESSION
/// made it, and `dispatch_list scope: session` has to go on separating them. A
/// build where every dispatch says it came from the daemon would look completely
/// healthy and would have quietly destroyed the answer to "what is MY session
/// running".
@Suite struct OneCoworkServesEverySessionJourney {

    /// TWO SESSIONS, ONE COWORK, AND THEY DO NOT SEE EACH OTHER'S WORK.
    ///
    /// The second session attaching proves the first left a daemon behind: with
    /// a server per session there would be nothing to attach to. That the two
    /// `session` listings are disjoint proves the daemon stamped each record
    /// with the session that made it rather than with its own facts.
    @Test func twoSessionsShareOneCoworkAndStillOwnTheirOwnWork() throws {
        let stage = try JourneyStage()
        let environment = try stage.configured(
            stage.backend("quick", running: try stage.script("quick", "#!/bin/sh\necho done\n")))
        defer { stopTheDaemon(servingIn: environment) }

        func sessionNamed(_ root: String) throws -> Outcome {
            var mine = environment
            // What a host session's own marks look like: cowork derives the
            // lineage `scope: session` filters on from exactly these.
            mine["COWORK_ROOT_ID"] = root
            return try attaching([
                { _ in Message.call(id: 1, "dispatch_start", [
                    "task": "say something", "backend": "quick",
                    "workspace": NSNull(), "intent": "Prove a session owns its work"]) },
                { _ in Message.call(id: 2, "dispatch_list", ["scope": "session"]) },
                { _ in Message.call(id: 3, "dispatch_list", ["scope": "global"]) },
            ], environment: mine)
        }

        let first = try sessionNamed("s_FIRST")
        let firstIdentifier = dispatchIdentifier(in: first.replies[1]?.text ?? "")
        #expect(!firstIdentifier.isEmpty, "the first session started no dispatch")
        let second = try sessionNamed("s_SECOND")
        let secondIdentifier = dispatchIdentifier(in: second.replies[1]?.text ?? "")
        #expect(!secondIdentifier.isEmpty, "the second session started no dispatch")

        #expect(firstIdentifier != secondIdentifier)

        // Each session's OWN view holds its own dispatch and not the other's.
        let mine = second.replies[2]?.text ?? ""
        #expect(mine.contains(secondIdentifier),
                "a session could not see the work it had just started")
        #expect(!mine.contains(firstIdentifier),
                "one cowork served two sessions and put their work in one bucket — `scope: session` stopped separating anybody")

        // And the crash-recovery view holds both, which is what says the two
        // really did share one records root rather than missing each other.
        let everything = second.replies[3]?.text ?? ""
        #expect(everything.contains(firstIdentifier))
        #expect(everything.contains(secondIdentifier))
    }

    /// A RECORD SAYS WHICH SESSION MADE IT, not which process served it.
    ///
    /// `origin-process-id` is walked for a launcher and a terminal on every
    /// record, and until the daemon it was the server's own pid because the
    /// server WAS the session. Two sessions through one cowork must still carry
    /// two different origins, or every panel that groups work by where it came
    /// from groups all of it under the daemon.
    @Test func aRecordCarriesTheSessionsOwnOriginAndNotTheDaemons() throws {
        let stage = try JourneyStage()
        let environment = try stage.configured(
            stage.backend("quick", running: try stage.script("quick", "#!/bin/sh\necho done\n")))
        defer { stopTheDaemon(servingIn: environment) }

        func origin() throws -> String {
            let outcome = try attaching([
                { _ in Message.call(id: 1, "dispatch_start", [
                    "task": "say something", "backend": "quick",
                    "workspace": NSNull(), "intent": "Prove a record knows its session"]) },
                { replies in
                    Message.call(id: 2, "dispatch_status",
                                 ["id": dispatchIdentifier(in: replies[1]?.text ?? "")])
                },
            ], environment: environment)
            return outcome.replies[2]?.text ?? ""
        }

        let first = try origin()
        let second = try origin()

        func processIdentifier(in status: String) -> String? {
            status.split(separator: "\n")
                .first { $0.hasPrefix("origin-process-id:") }
                .map { String($0) }
        }
        let one = try #require(processIdentifier(in: first))
        let other = try #require(processIdentifier(in: second))
        #expect(one != other,
                "two sessions through one cowork stamped their records with the same origin — the daemon's own, rather than each session's")
    }

    /// TWO SESSIONS STARTING AT THE SAME MOMENT LEAVE ONE COWORK.
    ///
    /// Both look, both find nothing, and both try to start one. The lock is what
    /// makes the answer "one daemon and two connections" rather than "two
    /// daemons on one records root", and nothing about the losing side is an
    /// error: it simply finds the winner and attaches.
    @Test func twoSessionsStartingAtOnceLeaveOneCowork() throws {
        let stage = try JourneyStage()
        let environment = try stage.configured(
            stage.backend("quick", running: try stage.script("quick", "#!/bin/sh\necho done\n")))
        defer { stopTheDaemon(servingIn: environment) }

        let both = DispatchGroup()
        for _ in 0..<2 {
            both.enter()
            Thread {
                _ = try? attaching([{ _ in Message.call(id: 1, "backend_list", [:]) }],
                                   environment: environment)
                both.leave()
            }.start()
        }
        #expect(both.wait(timeout: .now() + 60) == .success)

        let run = daemonRunDirectory(besidesConfigurationAt: environment["COWORK_CONFIG"]!)
        let serving = try #require(daemonProcess(in: run))
        #expect(kill(serving, 0) == 0, "nothing is serving after two sessions both started one")
        // ONE, and the pid file is the whole population: a second daemon would
        // have had to take the lock to write one, and it could not.
        let others = otherCoworksServing(environment["COWORK_CONFIG"]!, besides: serving)
        #expect(others.isEmpty, "two sessions racing left more than one cowork serving one root")
    }
}

/// Every OTHER cowork serving this configuration, which must always be none.
///
/// Found by asking the operating system rather than by reading cowork's own
/// pid file: a file says what one process wrote, and the question here is
/// whether a second process exists that never got to write anything.
func otherCoworksServing(_ configurationPath: String, besides serving: pid_t) -> [pid_t] {
    let listing = Process()
    listing.executableURL = URL(fileURLWithPath: "/bin/ps")
    listing.arguments = ["-Ao", "pid=,command="]
    let output = Pipe()
    listing.standardOutput = output
    try? listing.run()
    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    listing.waitUntilExit()
    return text.split(separator: "\n").compactMap { line in
        guard line.contains("cowork serve") else { return nil }
        guard let pid = pid_t(line.trimmingCharacters(in: .whitespaces)
            .prefix(while: { $0.isNumber })), pid != serving
        else { return nil }
        // Only one serving THIS configuration. Another lane's daemon on this
        // machine is none of this journey's business.
        var environmentOfIt = Process()
        environmentOfIt = Process()
        environmentOfIt.executableURL = URL(fileURLWithPath: "/bin/ps")
        environmentOfIt.arguments = ["-p", "\(pid)", "-Eo", "command="]
        let seen = Pipe()
        environmentOfIt.standardOutput = seen
        try? environmentOfIt.run()
        let described = String(decoding: seen.fileHandleForReading.readDataToEndOfFile(),
                               as: UTF8.self)
        environmentOfIt.waitUntilExit()
        return described.contains(configurationPath) ? pid : nil
    }
}
//: @use-case:end infra.daemon.one_cowork_serves_every_session

/// End the daemon a journey started, so a suite does not accumulate one per
/// test.
///
/// Addressed through the pid it wrote beside its own socket, never by name:
/// `pkill -f cowork` on this machine reaches the daemon serving whoever is
/// running the suite, and their live workers go with it.
func stopTheDaemon(servingIn environment: [String: String]) {
    guard let configuration = environment["COWORK_CONFIG"] else { return }
    let run = daemonRunDirectory(besidesConfigurationAt: configuration)
    guard let text = try? String(contentsOf: run.appendingPathComponent("cowork.pid"),
                                 encoding: .utf8),
          let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines))
    else { return }
    kill(pid, SIGTERM)
    // And the run directory with it, when the socket lives outside the stage
    // because the stage's own path was too long to hold one.
    try? FileManager.default.removeItem(at: run)
}

/// The same arithmetic the product does, so a journey looks where cowork put it.
func daemonRunDirectory(besidesConfigurationAt configurationPath: String) -> URL {
    let beside = URL(fileURLWithPath: configurationPath)
        .deletingLastPathComponent()
        .appendingPathComponent("run", isDirectory: true)
    if beside.appendingPathComponent("cowork.sock").path.utf8.count <= 104 - 3 {
        return beside
    }
    var hasher = SHA256()
    hasher.update(data: Data(configurationPath.utf8))
    let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined().prefix(16)
    return URL(fileURLWithPath: "/tmp/cowork-\(digest)", isDirectory: true)
}
