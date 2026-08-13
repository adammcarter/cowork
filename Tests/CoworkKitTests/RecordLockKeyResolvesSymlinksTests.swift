@testable import CoworkKit
import Foundation
import Testing

/// Two spellings of one real records root must derive one lock key, not two.
///
/// The key is keyed on the RESOLVED root rather than the string a caller
/// happened to type (`RecordLock.key`'s own docstring). `/tmp/x` and a symlink
/// pointing at it are one directory; two spellings that became two keys would
/// be two in-process gates over one record, and two stations reaching the same
/// real root by different spellings would both be handed "the" gate and both
/// proceed at once — the exact exclusion failure the resolution exists to
/// prevent.
///
/// `RecordLock.key` and the `Gates` table it feeds are both `private` to
/// `RecordLock.swift`, so this cannot assert on the derived string directly —
/// there is no seam for that without widening product visibility. What is
/// reachable through `@testable import` is `RecordLock`'s own `internal`
/// initialisers and `withExclusion`, so this proves the SAME thing the string
/// comparison would have: whether the direct spelling and the symlinked
/// spelling are handed the same gate, by holding one and watching whether the
/// other is made to wait for it. Two different lock FILES are used for the
/// two spellings, so the file lock (`flock`) can never be the thing providing
/// exclusion here — only a shared gate can.
@Suite
struct RecordLockKeyResolvesSymlinksTests {
    private let base: URL

    init() throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("record-lock-key-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    @Test func `a records root reached through a symlink shares its gate with the direct spelling`() throws {
        let real = base.appendingPathComponent("real-root")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let viaSymlink = base.appendingPathComponent("root-via-symlink")
        try FileManager.default.createSymbolicLink(at: viaSymlink, withDestinationURL: real)

        let id = DispatchID(value: "d_SYMLINK_KEY")
        let direct = RecordLock(root: real, dispatch: id,
                                file: base.appendingPathComponent("direct.lock"))
        let symlinked = RecordLock(root: viaSymlink, dispatch: id,
                                   file: base.appendingPathComponent("symlinked.lock"))

        let order = OrderedEvents()
        let holding = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)

        Thread {
            try? direct.withExclusion {
                order.record("direct-acquired")
                holding.signal()
                release.wait()
                order.record("direct-about-to-release")
            }
        }.start()

        guard holding.wait(timeout: .now() + .seconds(5)) == .success else {
            Issue.record("the direct spelling's claim never acquired its gate")
            release.signal()
            return
        }

        let secondDone = DispatchSemaphore(value: 0)
        Thread {
            try? symlinked.withExclusion {
                order.record("symlinked-acquired")
            }
            secondDone.signal()
        }.start()

        // If the two spellings share one gate, the symlinked attempt is parked
        // behind the direct one and cannot have recorded anything yet — nothing
        // else could still be making it wait, because the two claims lock
        // different files.
        let raced = secondDone.wait(timeout: .now() + .milliseconds(500))
        #expect(raced == .timedOut, """
            a claim reaching this root through a symlink proceeded while the direct \
            spelling still held the lock, which means the two spellings were handed \
            DIFFERENT gates — two stations over one real root would both hold "the" \
            lock at once and credit the same bytes twice: \(order.snapshot())
            """)

        release.signal()
        #expect(secondDone.wait(timeout: .now() + .seconds(5)) == .success,
                "the symlinked claim should proceed once the direct spelling lets go")

        #expect(order.snapshot() == ["direct-acquired", "direct-about-to-release", "symlinked-acquired"], """
            the two spellings of one real root must serialise through one gate, in \
            this order: \(order.snapshot())
            """)
    }
}

/// Records what happened, in order, from more than one thread.
private final class OrderedEvents: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [String] = []

    func record(_ event: String) { lock.withLock { events.append(event) } }
    func snapshot() -> [String] { lock.withLock { events } }
}
