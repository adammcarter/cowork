@testable import CoworkKit
import Foundation
import Testing

/// The disk mirror has its own two bounds. They are not aliases for the live
/// ring's memory limits: one source may be disabled with zero, while the total
/// prevents a population of otherwise bounded dispatches filling the disk.
@Suite
struct LiveMirrorRetentionTests {
    private struct TestOnlyMirrorRetention {
        let configuration: Configuration

        var bytesPerSource: Int {
            unimplemented("RetentionBudget.liveMirrorBytesPerSource has not been built")
            return -1
        }

        var bytesTotal: Int {
            unimplemented("RetentionBudget.liveMirrorBytesTotal has not been built")
            return -1
        }
    }

    private func read(_ retention: String = "") throws -> Configuration {
        try Configuration.read(try CoworkTOML.read("""
        [cli.helper]
        executable = "/bin/sh"
        args = ["-c", "true"]
        task_delivery = "stdin_raw"

        \(retention)
        """))
    }

    private func table(_ extra: String) -> String {
        """
        [retention]
        live_bytes_per_source = 1048576
        live_bytes_total = 67108864
        sealed_bytes_total = 1073741824
        \(extra)
        """
    }

    @Test func `defaults bound a mirror even when the user names no retention table`() throws {
        let retention = TestOnlyMirrorRetention(configuration: try read())

        #expect(retention.bytesPerSource == RetentionBudget.default.liveBytesPerSource)
        #expect(retention.bytesTotal == 256 << 20)

        #expect(throws: (any Error).self) {
            try read(table("live_miror_bytes_total = 4096"))
        }
    }

    @Test(arguments: [65_536, 0])
    func `one channel accepts a smaller bound or an explicit zero`(_ bytes: Int) throws {
        let configuration = try read(table("live_mirror_bytes_per_source = \(bytes)"))
        let retention = TestOnlyMirrorRetention(configuration: configuration)

        #expect(retention.bytesPerSource == bytes,
                "zero disables the mirror; it must never be read as unbounded")
    }

    @Test(arguments: ["live_mirror_bytes_per_source", "live_mirror_bytes_total"])
    func `both mirror keys belong to the closed retention schema`(_ key: String) {
        #expect(throws: Never.self) {
            try read(table("\(key) = 65536"))
        }
        #expect(throws: (any Error).self) {
            try read(table("\(key)_misspelt = 65536"))
        }
    }
}
