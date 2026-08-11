@testable import CoworkKit
import Foundation
import Testing

/// Usage evidence crosses a filesystem record without rewriting what old bytes mean.
@Suite
struct UsageEvidencePersistenceTests {
    private let root: URL
    private let store: FileSystemDispatchRecords

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("usage-evidence-\(UUID().uuidString)")
        store = try FileSystemDispatchRecords(root: root)
    }

    @Test func `observed usage round trips while old bytes remain silent`() throws {
        let evidence = UsageEvidence(source: .endpointUsageObject,
                                     promptTokens: 11, completionTokens: 1, totalTokens: 12)
        let id = DispatchID()
        try store.write(DispatchRecord(id: id, backend: "endpoint/model", task: "work",
                                       workspace: nil).carrying(usage: evidence))

        let restored = try #require(try store.record(id))
        #expect(restored.usage == evidence,
                "evidence observed at settlement survives a later filesystem reader")

        let old = DispatchID()
        let directory = root.appendingPathComponent(old.value)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bytes = """
        {"version":1,"id":"\(old.value)","backend":"helper","task":"old work",\
        "state":"succeeded","verdictState":"succeeded","verdictStrength":"exit_code_only"}
        """
        try Data(bytes.utf8).write(to: directory.appendingPathComponent("record.json"))

        let oldRecord = try #require(try store.record(old))
        #expect(oldRecord.usage == nil)
        let rendered = try Status(records: store).of(old).rendered
        #expect(!rendered.contains("usage:"),
                "absence is history, not an observed not_reported result")
    }
}
