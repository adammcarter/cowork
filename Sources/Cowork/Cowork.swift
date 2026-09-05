import ArgumentParser
import CoworkKit
// For `fcntl` and `F_SETNOSIGPIPE` on cowork's own stdout — see the call site.
import Darwin
import Foundation
import MCP

// The thin layer. Everything here is translation: MCP request in, CoworkKit
// call, MCP result out. Meaning lives in CoworkKit — nothing in this file
// decides anything, and a rule that appeared here rather than there would be a
// rule no test below the transport could reach.
//
// WHICH COWORK THIS INVOCATION IS, and it is a SUBCOMMAND rather than an
// environment variable. The modes differ in whether this process serves one
// session over its own stdio or many sessions over a socket, and getting that
// wrong is invisible: a leaked variable would silently return the owner's
// machine to one server per session with nothing anywhere saying so, while a
// subcommand cannot leak out of the command that carries it.
//
// ```
//   cowork monitor …   the watch command a dispatch's answer mints
//   cowork stdio       ONE session, on this process's own stdin and stdout.
//                      what cowork has always been, and what the journey
//                      suite drives.
//   cowork serve       THE DAEMON. one per configuration, on a socket beside
//                      it, serving every session on the machine.
//   cowork connect     the shim a client actually launches — and what a BARE
//                      invocation means, so `~/.claude.json` needs no edit.
// ```
//
// The verbs are DECLARED, once, and the declaration that parses them is the one
// that describes them: `cowork --help` says what cowork takes, and a word cowork
// does not know is refused BY NAME with `EX_USAGE`, never read as the bare
// invocation. `cowork stdioo` means somebody made a mistake, and answering it
// with a working session would hide the mistake behind something that appeared
// to work.
@main
struct Cowork: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "cowork",
        abstract: "Dispatch work to other agents and watch it.",
        discussion: """
            Saying nothing means `connect`: the shim a client launches, which \
            attaches this session to the cowork every session on the machine \
            shares. The other verbs are for cowork's own use and for the person \
            running it by hand.
            """,
        subcommands: [Monitor.self, Stdio.self, Serve.self, Worker.self, Connect.self],
        defaultSubcommand: Connect.self)
}

/// The watch command a dispatch's answer mints.
struct Monitor: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Watch one or more dispatches, or every dispatch a session started, until they settle.")

    @OptionGroup var asked: MonitorArguments

    func run() throws {
        // Validated by the parser before this runs; `invocation()` cannot fail
        // here, and the exit status is the monitor's own, as it always was.
        Foundation.exit(MonitorDirective.run(try asked.invocation()))
    }
}

/// One session, on this process's own stdin and stdout — what cowork has always
/// been, and what the journey suite drives.
struct Stdio: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Serve one session on this process's own stdin and stdout.")
    func run() async { await serveOneSessionOverStdio() }
}

/// The daemon: one per configuration, on a socket beside it, serving every
/// session on the machine.
struct Serve: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Be the cowork every session on this machine attaches to.")
    func run() async { await serveManySessionsOverASocket() }
}

/// THE CHILD'S OWN SURFACE, and never the parent's. Started by a WORKER as one
/// of its own MCP servers, so it inherits the environment cowork wrote and can
/// only ever speak for the one dispatch that environment names.
struct Worker: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Serve a worker its own tools: tell_parent, ask_parent, finish. Started by the worker, never by hand.")
    func run() async { await serveOneChildWorker() }
}

/// The shim a client actually launches — and what a BARE invocation means, so
/// `~/.claude.json` needs no edit. The word exists so a harness can be explicit.
struct Connect: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Attach this session to the shared cowork, starting it if it is not running. The default.")
    func run() async { await connectOneSessionThroughTheDaemon() }
}

/// One session, on this process's own stdin and stdout — cowork as it has always
/// been, and the mode the journey suite drives the built binary in.
func serveOneSessionOverStdio() async {
    let identity = SessionIdentity.own()
    let paths = Ground.paths(in: identity.environment)

    /// The configuration source, walked from `/` and acquired through a
    /// descriptor cowork holds for its whole life (ADR 032 clause 5 and
    /// clause 10). A configuration source is stated and everything else is
    /// refused BY NAME, before the file is parsed: the boundary that entitles
    /// cowork to open `.env` beside the configuration is exactly this walk.
    let source: ConfigurationSource
    do {
        source = try ConfigurationSource.acquire(at: paths.configuration)
    } catch {
        FileHandle.standardError.write(Data("cowork: \(error)\n".utf8))
        exit(78)   // EX_CONFIG
    }

    let ground: Ground
    let station: Station
    /// The workers a previous cowork detached and this one has taken over.
    let adoptable: [Ownership.Adoptable]
    do {
        ground = try Ground(configurationPath: paths.configuration,
                            recordsPath: paths.records)
        /// Reconciliation runs BEFORE the first tool is served, and serving
        /// waits for it.
        adoptable = try ground.reconcile()
        station = try await Station.make(ground: ground, identity: identity,
                                         source: source)
    } catch let refusal as Ground.Refused {
        FileHandle.standardError.write(Data("\(refusal.message)\n".utf8))
        exit(refusal.status)
    } catch {
        FileHandle.standardError.write(Data("cowork: \(error)\n".utf8))
        exit(70)   // EX_SOFTWARE
    }

    /// And the workers this cowork inherited, settled or watched.
    ///
    /// NO attachments, because a direct stdio cowork has no drain: it serves one
    /// session and dies with it, so it holds an adopted worker exactly as long
    /// as it is alive — which is what a session-scoped cowork has always meant,
    /// and the worker survives its death exactly as it survived the last one's.
    /// The credentials an adopted run is redacted with come from THIS cowork's
    /// file and environment — it is the one sealing the transcript.
    await ground.adopt(adoptable, credentials: ResolvedCredentials(
        launch: EnvironmentCredentials(), file: CredentialFile(besides: source)))

    /// Stderr is where every other start-up complaint goes, and it is the only
    /// stream a stdio server has that is not the protocol.
    for complaint in station.complaints {
        FileHandle.standardError.write(Data("\(complaint)\n".utf8))
    }

    let server = Station.makeServer()
    await station.mount(on: server)

    do {
        try await server.start(transport: StdioTransport())
    } catch {
        FileHandle.standardError.write(Data("cowork: \(error)\n".utf8))
        exit(70)   // EX_SOFTWARE
    }

    /// **Cowork may not die of a client that left.**
    ///
    /// Until diagnostics, cowork wrote to stdout only in answer to a request, so
    /// a write always had a reader by construction. A log line does not: it is
    /// sent when something happens, and what happens may be the client exiting.
    /// A write to a pipe with no reader raises SIGPIPE, whose default action
    /// terminates the process — so a session ending in the ordinary way could
    /// take cowork down by signal while it was still draining its workers.
    ///
    /// `F_SETNOSIGPIPE` turns that into `EPIPE` on this descriptor, which the
    /// send path already treats as an ordinary error.
    _ = fcntl(STDOUT_FILENO, F_SETNOSIGPIPE, 1)

    /// The one thing that awaits the transport on a diagnostic's behalf.
    /// Started AFTER the transport is serving, because `server.log` on a server
    /// with no connection is an error rather than a wait — and one reader rather
    /// than a task per event, so the order cowork said things in is the order a
    /// client reads them.
    let diagnostics = Task {
        for await event in station.diagnosticQueue {
            // A log line that could not be sent is not an incident. The client
            // may have gone, and the fact the line pointed at is already in the
            // record.
            try? await server.log(level: LogLevel(rawValue: event.level.rawValue) ?? .info,
                                  logger: "cowork", data: loggable(event))
        }
    }

    /// The age sweep, on the way up but behind the handshake. Started here,
    /// after the transport is serving, because the walk grows with the root and
    /// a caller waiting on a handshake should not be paying for cowork's
    /// housekeeping. Detached at background priority so it yields to a dispatch,
    /// a page or a seal rather than competing with them.
    let ttlSeconds = station.configuration.retention.ttlSeconds
    let expiry = Task.detached(priority: .background) {
        ground.sweepExpired(olderThan: ttlSeconds)
    }

    await server.waitUntilCompleted()

    // COWORK STOPS TALKING WHEN THE CLIENT STOPS LISTENING, and it stops here
    // rather than at the end. The transport is finished, so the only thing left
    // to hear a diagnostic is a pipe whose other end has usually gone — and the
    // drain below commits an ending for every live dispatch, which is a burst of
    // events with nobody to read them.
    diagnostics.cancel()
    station.diagnosticRelay.queue.finish()

    // The barrier. Cowork's workers are its own children: leaving without ending
    // them would hand every live dispatch to nobody, and a record left `running`
    // with its owner gone is work no later reader can account for.
    await station.registry.shutdown()

    // And the sweep, which the barrier waits for rather than abandons.
    await expiry.value
    await diagnostics.value
}
