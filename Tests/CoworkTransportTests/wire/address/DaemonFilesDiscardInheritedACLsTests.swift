import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("wire.address.daemon-files-discard-inherited-acls")
struct DaemonFilesDiscardInheritedACLsTests {
  // @use-case:wire.address.daemon-files-discard-inherited-acls#unit-tests.every-daemon-created-object-loses-inherited-grants
  @Test func `every daemon created object loses inherited grants`() async throws {
    let root = try TemporaryRoot()
    try FileACL.grantEveryone(root.url.path, inheriting: true)
    let records = FileRecordStore(root: root.url.appending(path: "records"))
    let id = RecordStage.mint()
    try await records.create(RecordStage.record(id))
    let output = try FileOutputStore(
      root: root.url.appending(path: "records"),
      ceilings: OutputCeilings(liveBytesPerSource: 3),
    )
    try await output.create(id)
    try await output.append(Data("secret".utf8), to: .stdout, of: id)
    try await output.seal(id)
    let files: any LaunchFileWriting = LaunchFileWriter(records: records)
    try await files.write(
      "private",
      to: root.url.appending(path: "workspace/nested/server.json").path,
      for: id,
    )
    let held = try FileLock().take(for: root.configuration)
    let address = try SocketAddress(forConfigurationAt: root.configuration)
    let listener = UnixListener()
    try await listener.take(address)
    _ = try Detacher()
      .recordServingProcess(at: DaemonPaths(configuration: root.configuration).servingProcess)
    let paths = try FileManager.default.subpathsOfDirectory(atPath: root.url.path)
    #expect(paths.count >= 12)
    for path in paths {
      #expect(try !FileACL.hasEntries(root.url.appending(path: path).path), "ACL on \(path)")
    }
    await listener.letGo()
    await held.release()
    _ = try await files.removeAll(for: id)
  }

  // @use-case:end wire.address.daemon-files-discard-inherited-acls#unit-tests.every-daemon-created-object-loses-inherited-grants

  // @use-case:wire.address.daemon-files-discard-inherited-acls#unit-tests.rewritten-and-sealed-output-clears-an-acl-added-to-its-parent
  @Test func `rewritten and sealed output clears an ACL added to its parent`() async throws {
    let root = try TemporaryRoot()
    let id = RecordStage.mint()
    let records = FileRecordStore(root: root.url)
    try await records.create(RecordStage.record(id))
    let directory = root.url.appending(path: "dispatches/\(id.value)")
    try FileACL.grantEveryone(directory.path, inheriting: true)
    let output = try FileOutputStore(
      root: root.url,
      ceilings: OutputCeilings(liveBytesPerSource: 3),
    )
    try await output.create(id)
    try await output.append(Data("private".utf8), to: .stdout, of: id)
    try await output.seal(id)
    try await records.continueWith("next", for: id)
    for name in ["record.json", "stdout.log", "output.json"] {
      #expect(try !FileACL.hasEntries(directory.appending(path: name).path), "ACL on \(name)")
    }
  }
  // @use-case:end wire.address.daemon-files-discard-inherited-acls#unit-tests.rewritten-and-sealed-output-clears-an-acl-added-to-its-parent
}
