import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import Testing
import TestSupport

@Suite("registry.cross-process.pages-stay-with-their-snapshot", .timeLimit(.minutes(1)))
struct PagesStayWithTheirSnapshotTests {
  // @use-case:registry.cross-process.pages-stay-with-their-snapshot#unit-tests.retained-and-connection-owned
  @Test func `retained and connection owned`() async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(stage: stage)
    let (task, _) = rig.start()
    let session = await rig.attach()
    let other = await rig.attach()
    await session.greeted()
    for index in 1 ... 3 {
      try await stage.records.create(WaitStage.record(DaemonStage.id(index)))
    }
    await session.ask(.list(
      request: "first",
      filter: LedgerFilter(),
      token: nil,
      offset: nil,
      limit: 1,
    ))
    guard case let .listed(token, first, next, _) = await session.answer(for: "first")?.result
    else {
      Issue.record("No first page")
      await rig.stop(task)
      return
    }
    #expect(first.map(\.id) == [DaemonStage.id(1)])
    #expect(next == 1)
    try await stage.records.create(WaitStage.record(DaemonStage.id(4)))
    await session.ask(.list(
      request: "next",
      filter: LedgerFilter(),
      token: token,
      offset: 1,
      limit: 9,
    ))
    if case let .listed(same, rest, last, _) = await session.answer(for: "next")?.result {
      #expect(same == token)
      #expect(rest.map(\.id) == [DaemonStage.id(2), DaemonStage.id(3)])
      #expect(last == nil)
    } else {
      Issue.record("No retained page")
    }
    await rejectForeignAndReplaced(token, session: session, other: other)
    await rig.stop(task)
  }

  // @use-case:end registry.cross-process.pages-stay-with-their-snapshot#unit-tests.retained-and-connection-owned

  // @use-case:registry.cross-process.pages-stay-with-their-snapshot#unit-tests.snapshot-cannot-erase-a-new-restriction
  @Test func `snapshot cannot erase A new restriction`() async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(stage: stage)
    let (task, _) = rig.start()
    let session = await rig.attach()
    await session.greeted()
    try await stage.records.create(WaitStage.record(DaemonStage.id(1)))
    await session.ask(.list(
      request: "first",
      filter: LedgerFilter(),
      token: nil,
      offset: nil,
      limit: 1,
    ))
    if case let .listed(token, _, _, _) = await session.answer(for: "first")?.result {
      await session.ask(.list(
        request: "changed",
        filter: LedgerFilter(backend: "other"),
        token: token,
        offset: 0,
        limit: 1,
      ))
      if case let .failed(said) = await session.answer(for: "changed")?.result,
         said == DaemonRefusal.cursorInvalid("").said
      {
        // A supplied restriction cannot be silently ignored by continuation.
      } else {
        Issue.record("Continuation erased a requested restriction")
      }
    } else {
      Issue.record("Missing snapshot")
    }
    await rig.stop(task)
  }

  // @use-case:end registry.cross-process.pages-stay-with-their-snapshot#unit-tests.snapshot-cannot-erase-a-new-restriction

  // @use-case:registry.cross-process.pages-stay-with-their-snapshot#unit-tests.terminal-and-out-of-range
  @Test(arguments: [
    0,
    1,
    3,
  ]) func `terminal and out of range`(_ count: Int) async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(stage: stage)
    let (task, _) = rig.start()
    let session = await rig.attach()
    await session.greeted()
    for index in 0 ..<
      count
    {
      try await stage.records.create(WaitStage.record(DaemonStage.id(index)))
    }
    await session.ask(.list(
      request: "first",
      filter: LedgerFilter(),
      token: nil,
      offset: nil,
      limit: 100,
    ))
    if case let .listed(token, records, next, _) = await session.answer(for: "first")?.result {
      #expect(records.count == count)
      #expect(next == nil)
      await session.ask(.list(
        request: "end",
        filter: LedgerFilter(),
        token: token,
        offset: count,
        limit: 1,
      ))
      if case let .listed(same, empty, next, _) = await session.answer(for: "end")?.result {
        #expect(same == token && empty.isEmpty && next == nil)
      } else {
        Issue.record("Exact terminal offset refused")
      }
      await session.ask(.list(
        request: "beyond",
        filter: LedgerFilter(),
        token: token,
        offset: count + 1,
        limit: 1,
      ))
      if case let .failed(said) = await session.answer(for: "beyond")?.result,
         said == LedgerFailure.invalidOffset.said
      {
        // The named result is the assertion.
      } else {
        Issue.record("Out-of-range offset accepted")
      }
    } else {
      Issue.record("Missing snapshot")
    }
    await rig.stop(task)
  }

  // @use-case:end registry.cross-process.pages-stay-with-their-snapshot#unit-tests.terminal-and-out-of-range

  // @use-case:registry.cross-process.pages-stay-with-their-snapshot#unit-tests.independent-snapshots-under-writes
  @Test(.soak) func `independent snapshots under writes`() async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(stage: stage)
    let (task, _) = rig.start()
    let ready = await rig.attach()
    await ready.greeted()
    for index in 0 ..<
      100
    {
      try await stage.records.create(WaitStage.record(DaemonStage.id(index)))
    }
    var views: [(MemorySession, String)] = []
    for _ in 0 ..< 20 {
      let session = await rig.attach()
      await session.ask(.list(
        request: "first",
        filter: LedgerFilter(),
        token: nil,
        offset: nil,
        limit: 1,
      ))
      if case let .listed(token, _, _, _) = await session.answer(for: "first")?.result {
        views.append((session, token))
      } else {
        Issue.record("Capture failed")
      }
    }
    for index in 100 ..<
      200
    {
      try await stage.records.create(WaitStage.record(DaemonStage.id(index)))
    }
    for (session, token) in views {
      await traverse(session, token: token)
    }
    await rig.stop(task)
  }

  // @use-case:end registry.cross-process.pages-stay-with-their-snapshot#unit-tests.independent-snapshots-under-writes

  // @use-case:registry.cross-process.pages-stay-with-their-snapshot#unit-tests.invalid-pages
  @Test(arguments: [
    0,
    1,
    2,
    3,
    4,
  ]) func `invalid pages`(_ variant: Int) async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(stage: stage)
    let (task, _) = rig.start()
    let session = await rig.attach()
    let offsets: [Int?] = [0, -1, Int.max, nil, nil]
    await session.ask(.list(
      request: "r",
      filter: LedgerFilter(),
      token: variant == 4 ? "" : nil,
      offset: offsets[variant],
      limit: variant == 3 ? 0 : 1,
    ))
    #expect(await eventually(within: .seconds(30)) { await session.answers.count == 1 })
    if case .listed = await session.answer(for: "r")?
      .result
    {
      Issue.record("Invalid page accepted")
    }
    #expect(await session.answers.count == 1)
    await rig.stop(task)
  }
  // @use-case:end registry.cross-process.pages-stay-with-their-snapshot#unit-tests.invalid-pages
}

private extension PagesStayWithTheirSnapshotTests {
  func rejectForeignAndReplaced(
    _ token: String,
    session: MemorySession,
    other: MemorySession,
  ) async {
    await other.ask(.list(
      request: "foreign",
      filter: LedgerFilter(),
      token: token,
      offset: 1,
      limit: 1,
    ))
    if case let .failed(said) = await other.answer(for: "foreign")?.result,
       said == DaemonRefusal.cursorInvalid("").said
    {
      // The named result is the assertion.
    } else {
      Issue.record("Foreign token accepted")
    }
    await session.ask(.list(
      request: "replace",
      filter: LedgerFilter(),
      token: nil,
      offset: nil,
      limit: 1,
    ))
    _ = await session.answer(for: "replace")
    await session.ask(.list(
      request: "old",
      filter: LedgerFilter(),
      token: token,
      offset: 1,
      limit: 1,
    ))
    if case let .failed(said) = await session.answer(for: "old")?.result,
       said == DaemonRefusal.cursorInvalid("").said
    {
      // The named result is the assertion.
    } else {
      Issue.record("Replaced token accepted")
    }
  }

  func traverse(_ session: MemorySession, token: String) async {
    var ids = [DaemonStage.id(0)]
    var offset: Int? = 1
    while let current = offset {
      await session.ask(.list(
        request: "p\(current)",
        filter: LedgerFilter(),
        token: token,
        offset: current,
        limit: 7,
      ))
      if case let .listed(same, page, next, _) = await session.answer(for: "p\(current)")?
        .result
      {
        #expect(same == token)
        ids.append(contentsOf: page.map(\.id))
        offset = next
      } else {
        Issue.record("Page failed")
        break
      }
    }
    #expect(ids == (0 ..< 100).map(DaemonStage.id))
    await session.hangUp()
    #expect(await eventually { await session.closes == 1 })
  }
}
