import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// Everything the worker writes is appended to its stream while it runs, and
/// the record stays running throughout.
@Suite("workers.launch.output-reaches-the-store-as-it-arrives")
struct OutputReachesTheStoreAsItArrivesTests {
  // @use-case:workers.launch.output-reaches-the-store-as-it-arrives#unit-tests.each-chunk-is-in-the-store-on-its-stream-before-the-worker-ends
  @Test func `each chunk is in the store on its stream before the worker ends`() async throws {
    let stage = LaunchStage(script: .init(
      stdout: Data("out".utf8), stderr: Data("err".utf8), lingers: .seconds(5),
    ))
    let handle = try await stage.launch()
    #expect(await eventually {
      let stdout = await stage.output.read(.stdout, of: stage.id).bytes
      let stderr = await stage.output.read(.stderr, of: stage.id).bytes
      return stdout == Data("out".utf8) && stderr == Data("err".utf8)
    })
    #expect(await stage.output.read(.stdout, of: stage.id).bytes == Data("out".utf8))
    #expect(await stage.output.read(.stderr, of: stage.id).bytes == Data("err".utf8))
    #expect(await stage.records.read(stage.id)?.state == .running)
    #expect(await !stage.output.read(.stdout, of: stage.id).sealed)
    await handle.cancel()
  }

  // @use-case:end workers.launch.output-reaches-the-store-as-it-arrives#unit-tests.each-chunk-is-in-the-store-on-its-stream-before-the-worker-ends

  // @use-case:workers.launch.output-reaches-the-store-as-it-arrives#unit-tests.hostile-and-binary-bytes-arrive-whole
  @Test(arguments: Hostile.strings)
  func `hostile and binary bytes arrive whole`(text: String) async throws {
    let stage = LaunchStage(script: .init(stdout: Data(text.utf8)))
    _ = try await (stage.launch()).settled()
    #expect(await stage.output.read(.stdout, of: stage.id).bytes == Data(text.utf8))
  }
  // @use-case:end workers.launch.output-reaches-the-store-as-it-arrives#unit-tests.hostile-and-binary-bytes-arrive-whole
}
