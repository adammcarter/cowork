@testable import CoworkKit
import Foundation
import Testing

/// A root occupying EXACTLY its ceiling is inside it, and nothing goes.
///
/// `sealed_bytes_total` is a total the root may occupy, not a total it must
/// stay under. A build that deleted at the boundary would spend a transcript
/// the ceiling never asked for, and it would do it on the one root a user could
/// have sized deliberately.
///
/// This is the boundary the `B01` mutation moves (`SealedOutputQuota.swift:200`,
/// `usage > ceiling` -> `usage >= ceiling`). It is written as the strongest
/// assertion the boundary admits — the answer AND every file — and it does not
/// kill that mutation, because the loop it guards re-tests the same comparison
/// one line later (`:202`) and breaks before touching anything. That is recorded
/// here rather than left for the next reader to rediscover.
@Suite
struct TheQuotaAtTheBoundaryTests {

    private func root(withGenerationsOf sizes: [Int]) throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("quota-boundary-\(UUID().uuidString)")
        for (index, size) in sizes.enumerated() {
            let home = root.appendingPathComponent(String(format: "d_%03d", index))
                .appendingPathComponent("output")
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            try Data(repeating: UInt8(ascii: "x"), count: size)
                .write(to: home.appendingPathComponent("g_1"))
        }
        return root
    }

    @Test(arguments: [([128, 128, 256], 512), ([1], 1), ([4096], 4096)])
    func `a root level with its ceiling loses nothing`(sizes: [Int], ceiling: Int) throws {
        let root = try root(withGenerationsOf: sizes)
        defer { try? FileManager.default.removeItem(at: root) }
        let before = SealedOutputQuota.occupants(under: root).map(\.file.path).sorted()
        #expect(SealedOutputQuota.usage(SealedOutputQuota.occupants(under: root)) == ceiling,
                "the fixture is not actually level with the ceiling, so it tests nothing")

        let left = SealedOutputQuota.reclaim(under: root, ceiling: ceiling)

        #expect(left == ceiling)
        #expect(SealedOutputQuota.occupants(under: root).map(\.file.path).sorted() == before, """
        a root occupying exactly its ceiling lost a generation. the ceiling is a total the root \
        may occupy, not one it must stay under.
        """)
    }

    @Test func `one byte over the ceiling does cost a generation`() throws {
        // The control on the test above: the boundary is only meaningful if the
        // step past it behaves differently, so the same fixture plus one byte
        // must lose something.
        let root = try root(withGenerationsOf: [128, 128, 257])
        defer { try? FileManager.default.removeItem(at: root) }

        let left = SealedOutputQuota.reclaim(under: root, ceiling: 512)

        #expect(left < 513)
        #expect(SealedOutputQuota.occupants(under: root).count == 2, """
        a root one byte over its ceiling kept every generation, so the ceiling enforced nothing.
        """)
    }
}
