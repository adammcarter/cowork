import CoworkBackends
import CoworkConfig
import CoworkContract
import CoworkFailures
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import CoworkWorkers
import Foundation

extension Daemon {
  func serve() async -> Departure {
    await DaemonService(
      attachments: attachments,
      lease: lease,
      signals: signals,
      accepting: accepting,
      clock: clock,
      watchingEvery: watchingEvery,
      drain: { await drain(because: $0) },
      tick: {
        // First, so an inheritance that fails never holds up letting go.
        await reapCompleted()
        try await retryInheritance()
      },
      attend: { await serve($0) },
      log: log,
    ).run()
  }

  /// ONE SESSION, for as long as it is attached.
  private func serve(_ connection: any SessionConnection) async {
    guard let hello = try? await connection.hello() else {
      await connection.close()
      return
    }
    /// RETIRING IS ASKED FIRST, before this session's build is even looked at.
    /// A daemon that went on serving same-build sessions while draining would
    /// extend its own drain indefinitely — every new session's work is another
    /// dispatch the new build has to wait for — and the whole point of
    /// retiring is that it ends.
    if let reason = await attachments.retiring {
      await connection.say(.retiring(reason: reason))
      await connection.close()
      return
    }
    guard hello.configurationPath == configurationPath else {
      await connection.say(.refused(
        message: "cowork is serving configuration \(configurationPath) and this session expects "
          + "\(ClientExcerpt.of(hello.configurationPath)) — one cowork is one configuration file.",
        status: 78,
      ))
      await connection.close()
      return
    }
    /// One daemon is one records root. A session expecting a different one is
    /// refused BY NAME rather than having its work filed somewhere it will
    /// never look for it.
    guard hello.recordsPath == recordsPath else {
      await connection.say(.refused(
        message: "cowork is serving \(recordsPath) and this session expects "
          + "\(ClientExcerpt.of(hello.recordsPath)) — one cowork is one records root.",
        status: 78,
      ))
      await connection.close()
      return
    }
    guard hello.build == build else {
      await meetADifferentBuild(hello, on: connection)
      return
    }
    await attend(hello, on: connection)
  }

  /// Admitted. From here the session is served under today's configuration —
  /// or under the last one that loaded, said plainly.
  private func attend(_ hello: SessionHello, on connection: any SessionConnection) async {
    var notes = await attachments.inheritanceRefusals
    // @use-case:tools.rendering.no-failure-detail-reaches-the-client#connection-note-worded
    if let refusal = await accepting.connectionRefusal {
      await failures.report(refusal)
      notes.append("cowork: refused connections — " + refusal.said.spoken)
    }
    // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#connection-note-worded
    guard let read = await snapshot(on: connection) else { return }
    if let note = read.note {
      notes.append(note)
    }

    let source = read.source
    guard await admit(hello, on: connection) else { return }
    let session = hello.origin.session
    await connection.say(.serving(
      notes: notes, resuming: attachments.live(for: session),
    ))

    let making = launchers ?? LauncherFactory(
      records: records,
      output: output,
      spawner: spawner,
      coworkExecutable: executablePath,
      clock: clock,
      workerRouting: ["COWORK_CONFIG": configurationPath, "COWORK_RECORDS": recordsPath],
      identifying: identifying,
      sealObserver: SealRetention(
        records: records,
        output: output,
        cutoff: { await retentionCutoff() },
      ),
    )
    let launcher = await making.launcher(for: source, credentials: credentials(for: hello))
    await serveRequests(
      connection,
      hello: hello,
      launcher: launcher,
      snapshot: SessionSnapshot(source: source, builtFrom: read.builtFrom, note: read.note),
    )
    await attachments.detach(session)
    await connection.close()
  }

  /// Today's file, read afresh for this session, or the last one that loaded
  /// with a note saying so. Nil when there is nothing to serve, and the
  /// session has been refused.
  private func snapshot(on connection: any SessionConnection) async -> SessionSnapshot? {
    // @use-case:daemon.configuration.an-attached-session-is-told-its-file-has-changed#built-from
    let (read, builtFrom) = await lastGood.rereadFingerprinted()
    // @use-case:end daemon.configuration.an-attached-session-is-told-its-file-has-changed#built-from
    switch read {
    case let .loaded(fresh):
      return SessionSnapshot(source: fresh, builtFrom: builtFrom, note: nil)
    case let .keptLastGood(held, because: reason):
      guard let held else {
        await connection.say(.refused(reason, status: 78))
        await connection.close()
        return nil
      }
      // SAID, on this connection, by its word. A session running under a
      // snapshot that is not what the file says is a fact it is entitled to,
      // and the silent version of this is somebody editing a file and
      // wondering why nothing changed.
      return SessionSnapshot(
        source: held,
        builtFrom: builtFrom,
        note: Self.servingLastGood(because: reason),
      )
    }
  }

  /// The note a session attaching under the last good configuration is given:
  /// the word, and what it is being served. Which file, and what is wrong with
  /// it, went to the daemon's own stderr when the read failed.
  private static func servingLastGood(because reason: ConfigurationFault) -> String {
    // @use-case:daemon.configuration.the-session-is-told-the-file-would-not-load#note-says-the-word
    "cowork: \(reason.word.text) — today's file would not load; "
      + "serving the last configuration that loaded."
    // @use-case:end daemon.configuration.the-session-is-told-the-file-would-not-load#note-says-the-word
  }

  /// **A DIFFERENT BUILD MEANS THIS DAEMON IS THE OLD ONE** — but only one
  /// different build is a new install: the one now sitting at this daemon's own
  /// path. Any other is a stray, and is refused by name rather than allowed to
  /// retire the daemon every other session on the machine is using. Measured
  /// 2026-09-03: two such strays retired the installed daemon under three
  /// hour-long workers.
  private func meetADifferentBuild(
    _ hello: SessionHello, on connection: any SessionConnection,
  ) async {
    guard isInstalled(hello) else {
      let supplied = hello.executablePath == executablePath
        ? "the claimed install" : hello.executablePath ?? "an unknown path"
      await connection.say(.refused(
        message: "cowork: this session is a different build "
          + "(\(ClientExcerpt.of(supplied))) from the cowork serving this "
          + "machine. Install it, or run it against a configuration "
          + "of its own.",
        status: 78,
      ))
      await connection.close()
      return
    }
    await attachments.retire(because: "a newer cowork is installed")
    /// LET GO NOW, not when the last worker finishes. Whoever just connected
    /// starts the new build the moment the way in is free, and this daemon
    /// drains off to one side. Before this, a retiring daemon held the way in
    /// for as long as its longest worker and refused everybody meanwhile.
    await lease.surrender(accepting)
    let live = await attachments.liveCount
    await connection.say(.retiring(reason: live == 0
        ? "a newer cowork is installed and this one has nothing left to finish"
        : "a newer cowork is installed; this one is finishing \(live) dispatch"
        + (live == 1 ? "" : "es") + " before it goes"))
    await connection.close()
  }

  /// Attached, unless the daemon retired since this session was let in: then
  /// it is told so, as it would have been at the door.
  func admit(_ hello: SessionHello, on connection: any SessionConnection) async -> Bool {
    guard await attachments.attach(hello) else {
      await connection.say(.retiring(reason: attachments.retiring ?? "asked to"))
      await connection.close()
      return false
    }
    return true
  }

  /// Asked by a session that started this daemon and closed before it used
  /// it. Retires, and lets the way in go as a new install's retirement does,
  /// only while no other session is attached.
  func retireIfAlone() async -> RegistryResult {
    guard await attachments.retireIfAlone(
      because: "it was started for a session that closed before it was used",
    ) else {
      return await say(DaemonRefusal.retireInUse)
    }
    await lease.surrender(accepting)
    return .retired
  }

  private func isInstalled(_ hello: SessionHello) -> Bool {
    guard hello.executablePath == executablePath else { return false }
    let installed = naming.build(of: executablePath)
    return installed != ExecutableDigest.unknown && installed != build && installed == hello.build
  }
}
