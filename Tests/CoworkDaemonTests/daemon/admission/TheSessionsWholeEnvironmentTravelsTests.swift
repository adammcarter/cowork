import CoworkConfig
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// The environment travels whole because the lineage and the credentials live
/// in it. Sending a chosen subset would mean deciding, in the daemon, which of
/// a user's own variables their own worker is allowed to see — and getting that
/// list wrong is silent.
@Suite("daemon.admission.the-sessions-whole-environment-travels")
struct TheSessionsWholeEnvironmentTravelsTests {
  // @use-case:daemon.admission.the-sessions-whole-environment-travels#unit-tests.two-hundred-variables-arrive-byte-for-byte-hostile-ones-included
  @Test func `two hundred variables arrive byte for byte, hostile ones included`() async throws {
    let stage = try DaemonStage()
    var stated: [String: String] = [:]
    for number in 0 ..< 200 {
      stated["VAR_\(number)"] = Hostile.strings[number % Hostile.strings.count]
    }
    let hello = stage.hello(session: "s_one", environment: stated)
    let running = stage.start()
    let session = await stage.attach(hello)
    #expect(await eventually { await session.greeting != nil })

    let held = await stage.daemon.attachments.said(by: "s_one")
    #expect(held?.environment == hello.environment)
    for (name, value) in stated {
      #expect(held?.environment[name] == value, "\(name)")
    }
    await stage.stop(running)
  }

  // @use-case:end daemon.admission.the-sessions-whole-environment-travels#unit-tests.two-hundred-variables-arrive-byte-for-byte-hostile-ones-included

  // @use-case:daemon.admission.the-sessions-whole-environment-travels#unit-tests.a-credential-the-row-names-is-answered-from-the-session-s-own-shell
  @Test func `a credential the row names is answered from the session's own shell`() async throws {
    var row = LaunchStage.minimalRow()
    row.credential = CredentialReference(variable: "SESSION_KEY")
    let stage = try DaemonStage(afterwards: .loads(MockScriptedConfiguration.oneRow(row)))
    let running = stage.start()
    let session = await stage.attach(
      stage.hello(environment: ["SESSION_KEY": "from-their-shell"]),
    )
    #expect(await eventually { await session.greeting != nil })

    await session.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await stage.spawner.specs.count == 1 })

    #expect(await stage.spawner.specs[0].environment["SESSION_KEY"] == "from-their-shell")
    await stage.stop(running)
  }

  // @use-case:end daemon.admission.the-sessions-whole-environment-travels#unit-tests.a-credential-the-row-names-is-answered-from-the-session-s-own-shell

  // @use-case:daemon.admission.the-sessions-whole-environment-travels#unit-tests.two-sessions-holding-different-values-for-one-variable-each-get-their-own
  @Test func `two sessions holding different values for one variable each get their own`()
    async throws
  {
    var row = LaunchStage.minimalRow()
    row.credential = CredentialReference(variable: "SESSION_KEY")
    let stage = try DaemonStage(afterwards: .loads(MockScriptedConfiguration.oneRow(row)))
    let running = stage.start()
    let one = await stage.attach(
      stage.hello(session: "s_one", environment: ["SESSION_KEY": "theirs"]),
    )
    let other = await stage.attach(
      stage.hello(session: "s_other", environment: ["SESSION_KEY": "mine"]),
    )
    #expect(await eventually { await other.greeting != nil })

    await one.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await stage.spawner.specs.count == 1 })
    await other.ask(.start(stage.request(2), row: "c"))
    #expect(await eventually { await stage.spawner.specs.count == 2 })

    let keys = await stage.spawner.specs.map { $0.environment["SESSION_KEY"] }
    #expect(keys == ["theirs", "mine"])
    await stage.stop(running)
  }

  // @use-case:end daemon.admission.the-sessions-whole-environment-travels#unit-tests.two-sessions-holding-different-values-for-one-variable-each-get-their-own

  // @use-case:daemon.admission.the-sessions-whole-environment-travels#unit-tests.a-session-that-states-nothing-at-all-is-still-served
  @Test func `a session that states nothing at all is still served`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello(session: nil, environment: [:]))
    #expect(await eventually { await session.greeting != nil })

    #expect(await session.greeting == .serving(notes: [], resuming: []))
    #expect(await stage.daemon.attachments.said(by: "pid-900")?.environment.isEmpty == true)
    await stage.stop(running)
  }
  // @use-case:end daemon.admission.the-sessions-whole-environment-travels#unit-tests.a-session-that-states-nothing-at-all-is-still-served
}
