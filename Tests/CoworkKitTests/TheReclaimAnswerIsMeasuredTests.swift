@testable import CoworkKit
import Foundation
import Testing

/// `SealedOutputQuota.reclaim` answers with what the root will REPORT next
/// time it is measured — never with the ceiling it was asked to enforce.
///
/// The distinction is the whole of the type's own argument (`SealedOutputQuota`
/// header, "UNLINK FREES NOTHING"): what is subtracted is a fact about what the
/// next measurement will find, and it is not what the disk gave back. A build
/// that answered `ceiling` would be stating that the root is exactly full
/// whenever it enforced anything — which is true only by coincidence, and is a
/// claim cowork has not established.
///
/// Written because nothing in the repo read that return value at all. Its one
/// production caller (`OutputGeneration.seal`, `OutputGeneration.swift:229`)
/// discards it, so no journey can see it and the rule was defended by nobody.
@Suite
struct TheReclaimAnswerIsMeasuredTests {

    /// A records root holding one generation per dispatch, each of a chosen size.
    ///
    /// No manifests: a published generation carrying no order is exactly the
    /// `(rank: 1, sequence: 0, path)` case, so the path breaks every tie and
    /// the reclamation order is settled rather than whatever the directory
    /// happened to list first.
    private func root(withGenerationsOf sizes: [Int]) throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("reclaim-answer-\(UUID().uuidString)")
        for (index, size) in sizes.enumerated() {
            let home = root.appendingPathComponent(String(format: "d_%03d", index))
                .appendingPathComponent("output")
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            let file = home.appendingPathComponent("g_1")
            try Data(repeating: UInt8(ascii: "x"), count: size).write(to: file)
        }
        return root
    }

    @Test func `the answer is what is left, not the ceiling it enforced`() throws {
        let root = try root(withGenerationsOf: [100, 100, 100])
        defer { try? FileManager.default.removeItem(at: root) }

        // 300 occupied against a 150 ceiling. Two generations go — the second
        // takes it to 100, which is UNDER the ceiling rather than level with
        // it, because a removal is a whole file and not a top-up.
        let left = SealedOutputQuota.reclaim(under: root, ceiling: 150)

        #expect(left == 100, """
        reclaim answered \(left) for a root it took to 100 bytes against a ceiling of 150. \
        the answer is the usage the next measurement will find, and a build that answered the \
        CEILING would be claiming the root is exactly full every time it enforced anything.
        """)
        #expect(left == SealedOutputQuota.usage(SealedOutputQuota.occupants(under: root)), """
        the answer disagrees with what the filesystem now reports about this root, which is the \
        one thing it is defined to be.
        """)
    }

    @Test func `a ceiling nothing can satisfy is answered with the overshoot`() throws {
        // One generation larger than the whole ceiling: the pass ends with the
        // candidates, and what is left is still over. Answering `ceiling` here
        // would report a root inside a limit it is provably outside.
        let root = try root(withGenerationsOf: [4096])
        defer { try? FileManager.default.removeItem(at: root) }

        let left = SealedOutputQuota.reclaim(under: root, ceiling: 10)

        #expect(left == 0 || left == 4096)
        #expect(left != 10, """
        reclaim answered its own ceiling for a root it could not bring under it. one pass and \
        never a loop is the rule; reporting the ceiling would hide that the pass ran out of \
        candidates with the root still over.
        """)
    }
}
