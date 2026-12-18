import CoworkRecords
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.detached.seals-kernel-streams")
struct SealsKernelStreamsTests {
  // @use-case:workers.detached.seals-kernel-streams#unit-tests.kernel-bytes-exceed-ceilings-until-seal
  @Test func `kernel bytes exceed ceilings until seal`() async throws {
    let root = try TemporaryRoot()
    let release = root.url.appending(path: "release-worker")
    let stage = try DetachedStage(
      script: "printf 0123456789; while [ ! -f \(shellLiteral(release.path)) ]; " +
        "do sleep 0.01; done; printf tail",
      root: root,
      ceilings: OutputCeilings(liveBytesPerSource: 4, liveBytesTotal: 8),
    )
    let handle = try await stage.launch()
    defer { try? Data().write(to: release) }
    #expect(await eventually(within: .seconds(30)) {
      await (try? stage.output.read(.stdout, of: stage.id).bytes.count) == 10
    })
    let live = try await stage.output.read(.stdout, of: stage.id)
    #expect(!live.sealed)
    #expect(live.droppedBytes == 0)
    try Data().write(to: release)
    #expect(try await handle.settled().state == .succeeded)
    let sealed = try await FileOutputStore(root: stage.root.url).read(.stdout, of: stage.id)
    #expect(sealed.sealed)
    #expect(sealed.bytes == Data("tail".utf8))
    #expect(sealed.droppedBytes == 10)
  }

  // @use-case:end workers.detached.seals-kernel-streams#unit-tests.kernel-bytes-exceed-ceilings-until-seal

  // @use-case:workers.detached.seals-kernel-streams#unit-tests.successor-redacts-across-chunks-before-retaining-the-tail
  @Test func `successor redacts across chunks before retaining the tail`() async throws {
    let stage = try DetachedStage(script: "")
    try await prepare(stage)
    let streams = try await stage.output.kernelStreams(stage.id, input: Data())
    let secret = "detached-test-credential"
    try streams.output.write(contentsOf: Data(repeating: 65, count: 65530))
    try streams.output.write(contentsOf: Data((secret + " suffix").utf8))
    try streams.output.close()
    try streams.errors.close()
    try streams.input.close()
    let successor: any KernelOutputStoring = try FileOutputStore(
      root: stage.root.url,
      ceilings: OutputCeilings(liveBytesPerSource: 40),
    )
    try await successor.finalize(stage.id, transforming: { DetachedRedactor(secrets: [secret]) })
    let sealed = try await successor.read(.stdout, of: stage.id)
    let text = String(decoding: sealed.bytes, as: UTF8.self)
    #expect(!text.contains(secret))
    #expect(text.contains("[cowork-redacted-credential] suffix"))
    #expect(sealed.bytes.count == 40)
    #expect(sealed.sealed)
    var status = stat()
    #expect(lstat(stage.stream("stdout").path, &status) == 0)
    #expect(status.st_mode & 0o777 == 0o400)
    #expect(try !FileACL.hasEntries(stage.stream("stdout").path))
  }

  // @use-case:end workers.detached.seals-kernel-streams#unit-tests.successor-redacts-across-chunks-before-retaining-the-tail

  // @use-case:workers.detached.seals-kernel-streams#unit-tests.unsafe-kernel-stream-refuses
  @Test(arguments: ["symlink", "fifo", "hardlink"])
  func `unsafe kernel stream refuses`(_ kind: String) async throws {
    let stage = try DetachedStage(script: "")
    try await prepare(stage)
    let target = stage.root.url.appending(path: "unrelated")
    try Data("untouched".utf8).write(to: target)
    let path = stage.stream("stdout").path
    switch kind {
    case "symlink": #expect(symlink(target.path, path) == 0)
    case "fifo": #expect(mkfifo(path, 0o600) == 0)
    default: #expect(link(target.path, path) == 0)
    }
    await #expect(throws: OutputStoreFailure.self) {
      _ = try await stage.output.kernelStreams(stage.id, input: Data())
    }
    #expect(try Data(contentsOf: target) == Data("untouched".utf8))
  }

  // @use-case:end workers.detached.seals-kernel-streams#unit-tests.unsafe-kernel-stream-refuses

  // @use-case:workers.detached.seals-kernel-streams#unit-tests.pipe-append-cannot-replace-a-live-kernel-inode
  @Test func `pipe append cannot replace a live kernel inode`() async throws {
    let stage = try DetachedStage(
      script: "",
      ceilings: OutputCeilings(liveBytesPerSource: 4, liveBytesTotal: 8),
    )
    try await prepare(stage)
    let streams = try await stage.output.kernelStreams(stage.id, input: Data())
    try streams.output.write(contentsOf: Data("0123456789".utf8))
    let other = WaitStage.mint(seed: 902)
    try await stage.records.create(Record(
      id: other, backend: "c", intent: "pipe", origin: Origin(session: "s"), startedAt: Date(),
    ))
    try await stage.output.create(other)
    try await stage.output.append(Data("other bytes".utf8), to: .stdout, of: other)
    try streams.output.write(contentsOf: Data("tail".utf8))
    #expect(try await stage.output.read(.stdout, of: stage.id).bytes == Data("0123456789tail".utf8))
  }

  // @use-case:end workers.detached.seals-kernel-streams#unit-tests.pipe-append-cannot-replace-a-live-kernel-inode

  // @use-case:workers.detached.seals-kernel-streams#unit-tests.large-stream-seals-to-bounded-tail
  @Test(.soak) func `large stream seals to bounded tail`() async throws {
    let stage = try DetachedStage(
      script: "/usr/bin/head -c 8388608 /dev/zero; printf tail",
      ceilings: OutputCeilings(liveBytesPerSource: 4),
    )
    #expect(try await stage.launch().settled().state == .succeeded)
    let output = try await stage.output.read(.stdout, of: stage.id)
    #expect(output.bytes == Data("tail".utf8))
    #expect(output.droppedBytes == 8_388_608)
  }
  // @use-case:end workers.detached.seals-kernel-streams#unit-tests.large-stream-seals-to-bounded-tail
}

private extension SealsKernelStreamsTests {
  func shellLiteral(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
  }

  func prepare(_ stage: DetachedStage) async throws {
    try await stage.records.create(Record(
      id: stage.id,
      backend: "c",
      intent: "kernel output",
      origin: Origin(session: "s"),
      startedAt: Date(),
    ))
    try await stage.output.create(stage.id)
  }
}
