import CoworkConfig
import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A host that names its own session in an environment variable lets the same
/// conversation keep one label across a reconnect. Which variables those are
/// is the configuration's to say: cowork's source names no product.
@Suite(
  "wire.hello.lineage-is-the-first-configured-name-the-session-states",
  .timeLimit(.minutes(1)),
)
struct LineageIsTheFirstConfiguredNameTheSessionStatesTests {
  // @use-case:wire.hello.lineage-is-the-first-configured-name-the-session-states#unit-tests.the-first-configured-name-the-session-states-is-its-label
  @Test(arguments: [
    ("only the second name is stated", ["HOST_B": "b-1"], "b-1"),
    ("both are stated, so the first wins", ["HOST_A": "a-1", "HOST_B": "b-1"], "a-1"),
    ("an empty first is no first", ["HOST_A": "", "HOST_B": "b-1"], "b-1"),
  ])
  func `the first configured name the session states is its label`(
    _ what: String,
    environment: [String: String],
    label: String,
  ) {
    let hello = Self.introduce(environment, labelledBy: ["HOST_A", "HOST_B"])

    #expect(hello.lineage == label, "\(what)")
    #expect(hello.origin.session == label, "\(what)")
    #expect(hello.isLabelled, "\(what)")
  }

  // @use-case:end wire.hello.lineage-is-the-first-configured-name-the-session-states#unit-tests.the-first-configured-name-the-session-states-is-its-label

  // @use-case:wire.hello.lineage-is-the-first-configured-name-the-session-states#unit-tests.a-label-that-cannot-be-a-label-is-passed-over
  @Test(arguments: [
    ("longer than a label may be", String(repeating: "x", count: 257)),
    ("carrying a control character", "a\nb"),
  ])
  func `a label that cannot be a label is passed over`(_ what: String, value: String) {
    let hello = Self.introduce(["HOST_A": value, "HOST_B": "b-1"], labelledBy: ["HOST_A", "HOST_B"])

    #expect(hello.origin.session == "b-1", "\(what)")
  }

  // @use-case:end wire.hello.lineage-is-the-first-configured-name-the-session-states#unit-tests.a-label-that-cannot-be-a-label-is-passed-over

  // @use-case:wire.hello.lineage-is-the-first-configured-name-the-session-states#unit-tests.with-no-name-configured-the-session-is-filed-exactly-as-before
  @Test(arguments: [
    ("no name configured, nothing stated", [:], [], "pid-4242"),
    ("no name configured, the host's variable ignored", ["HOST_A": "a-1"], [], "pid-4242"),
    ("a configured name the session does not state", [:], ["HOST_A"], "pid-4242"),
    (
      "the session's own lineage still wins",
      ["COWORK_SESSION": "s_own", "HOST_A": "a-1"],
      ["HOST_A"],
      "s_own",
    ),
  ])
  func `with no name configured the session is filed exactly as before`(
    _ what: String,
    environment: [String: String],
    names: [String],
    session: String,
  ) {
    let hello = Self.introduce(environment, labelledBy: names)

    #expect(hello.origin.session == session, "\(what)")
    #expect(!hello.isLabelled, "\(what): no grace for a session that is not labelled")
  }

  // @use-case:end wire.hello.lineage-is-the-first-configured-name-the-session-states#unit-tests.with-no-name-configured-the-session-is-filed-exactly-as-before

  // @use-case:wire.hello.lineage-is-the-first-configured-name-the-session-states#unit-tests.a-hello-from-before-the-label-existed-is-filed-under-its-process
  @Test func `a hello from before the label existed is filed under its process`() throws {
    let line = """
    {"processID":77,"workingDirectory":"/w","environment":{"HOST_A":"a-1"},\
    "recordsPath":"/r","configurationPath":"/c","build":"sha"}
    """

    let hello = try WireCoder().decode(SessionHello.self, from: line)

    #expect(hello.lineage == nil)
    #expect(hello.origin.session == "pid-77")
  }

  // @use-case:end wire.hello.lineage-is-the-first-configured-name-the-session-states#unit-tests.a-hello-from-before-the-label-existed-is-filed-under-its-process

  // @use-case:wire.hello.lineage-is-the-first-configured-name-the-session-states#unit-tests.the-daemon-files-the-work-under-the-label-the-session-states
  @Test func `the daemon files the work under the label the session states`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let hello = stage.hello(session: nil, lineage: "conversation-1")
    let first = await stage.attach(hello)
    await first.greeted()
    await first.ask(.start(stage.request(1), row: "c"))
    // Spawned only once the dispatch is reserved, so held from here on.
    await stage.spawner.spawned(1)
    try #require(await stage.spawner.handles.count == 1)
    await stage.daemon.attachments.launchComplete(DaemonStage.id(1))
    #expect(await stage.daemon.attachments.liveCount == 1)

    let record = try #require(try await stage.records.read(DaemonStage.id(1)))
    #expect(record.origin.session == "conversation-1")
    #expect(record.origin.session == hello.origin.session, "the session scopes by the same label")

    await first.hangUp()
    await first.closed()
    #expect(await first.closes == 1)
    let again = await stage.attach(stage.hello(session: nil, pid: 901, lineage: "conversation-1"))
    await again.greeted()
    #expect(await again.greeting == .serving(notes: [], resuming: [DaemonStage.id(1)]))
    await stage.stop(running)
  }

  // @use-case:end wire.hello.lineage-is-the-first-configured-name-the-session-states#unit-tests.the-daemon-files-the-work-under-the-label-the-session-states

  // @use-case:wire.hello.lineage-is-the-first-configured-name-the-session-states#unit-tests.the-configuration-names-the-variables-and-refuses-a-bad-name
  @Test func `the configuration names the variables and refuses a bad name`() throws {
    let named = V1Loader().load(Self.document(labelFrom: ["HOST_A", "HOST_B"]))
    let absent = V1Loader().load(Self.document(labelFrom: nil))
    let bad = V1Loader().load(Self.document(labelFrom: ["HOST_A", "not-a-name"]))

    #expect(try #require(named.configuration).general.sessionLabels == ["HOST_A", "HOST_B"])
    #expect(try #require(absent.configuration).general.sessionLabels.isEmpty)
    #expect(bad.configuration == nil)
    #expect(bad.refusals.map(\.message).joined().contains("general.sessions.label_from"))
  }
  // @use-case:end wire.hello.lineage-is-the-first-configured-name-the-session-states#unit-tests.the-configuration-names-the-variables-and-refuses-a-bad-name
}

private extension LineageIsTheFirstConfiguredNameTheSessionStatesTests {
  static func introduce(
    _ environment: [String: String],
    labelledBy names: [String],
  ) -> SessionHello {
    Introduction(
      of: MockStatedProcess(processID: 4242, environment: environment),
      naming: MockNamedBuilds(otherwise: "sha-x"),
    )
    .hello(recordsPath: "/records", configurationPath: "/config.toml", labelledBy: names)
  }

  static func document(labelFrom names: [String]?) -> [String: ConfigValue] {
    var general: [String: ConfigValue] = [:]
    if let names {
      general["sessions"] = .table(["label_from": .array(names.map(ConfigValue.string))])
    }
    return [
      "schema": .integer(1),
      "general": .table(general),
      "cli": .table(["c": .table([
        "executable": .string("/bin/c"),
        "args": .array([.string("{task}")]),
        "task_delivery": .string("argv"),
        "approval": .string("auto"),
        "output": .string("raw"),
        "verdict": .string("exit_code"),
      ])]),
    ]
  }
}
