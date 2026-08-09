@testable import CoworkKit
import Foundation
import Testing

/// The live mirror drains a cursor over the ring without changing what the
/// terminal seal will retain.
///
/// `CaptureRing.read(since:)` deliberately does not exist at RED. The adapter
/// below is the smallest test-only compile seam: it forwards the ring's
/// existing operations and records an unimplemented issue only for the missing
/// read. GREEN replaces that one body with the production call; nothing in
/// `Sources/` is needed to make RED compile.
@Suite
struct CaptureRingReadTests {
    private struct Read: Sendable {
        let bytes: Data
        let gap: UInt64
        let cursor: UInt64
    }

    private protocol Reading: Sendable {
        func append(_ bytes: Data)
        func read(since cursor: UInt64) -> Read
        func freezeAndSnapshot() -> CapturedSource
    }

    private final class TestOnlyRing: Reading, @unchecked Sendable {
        private let ring: CaptureRing

        init(capacity: Int) {
            ring = CaptureRing(capacity: capacity)
        }

        func append(_ bytes: Data) {
            ring.append(bytes)
        }

        func read(since cursor: UInt64) -> Read {
            unimplemented("CaptureRing.read(since:) has not been built")
            return Read(bytes: Data(), gap: 0, cursor: cursor)
        }

        func freezeAndSnapshot() -> CapturedSource {
            ring.freezeAndSnapshot()
        }
    }

    struct CursorCase: Sendable, CustomTestStringConvertible {
        let name: String
        let capacity: Int
        let accepted: Data
        let cursor: UInt64
        let bytes: Data
        let gap: UInt64
        let next: UInt64

        var testDescription: String { name }
    }

    private final class ReadBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Read?

        func store(_ read: Read) {
            lock.withLock { value = read }
        }

        func load() -> Read? {
            lock.withLock { value }
        }
    }

    private static let cursorCases = [
        CursorCase(name: "zero", capacity: 8,
                   accepted: Data("0123456789AB".utf8), cursor: 0,
                   bytes: Data("456789AB".utf8), gap: 4, next: 12),
        CursorCase(name: "mid-ring", capacity: 8,
                   accepted: Data("0123456789AB".utf8), cursor: 6,
                   bytes: Data("6789AB".utf8), gap: 0, next: 12),
        CursorCase(name: "exactly accepted", capacity: 8,
                   accepted: Data("0123456789AB".utf8), cursor: 12,
                   bytes: Data(), gap: 0, next: 12),
        CursorCase(name: "one before eviction boundary", capacity: 8,
                   accepted: Data("0123456789AB".utf8), cursor: 3,
                   bytes: Data("456789AB".utf8), gap: 1, next: 12),
        CursorCase(name: "past a full wrap", capacity: 8,
                   accepted: Data((0..<20).map(UInt8.init)), cursor: 12,
                   bytes: Data((12..<20).map(UInt8.init)), gap: 0, next: 20),
    ]

    @Test func `reads everything accepted after the cursor without consuming the tail`() {
        let ring = TestOnlyRing(capacity: 8)
        ring.append(Data("abcdefgh".utf8))

        let read = ring.read(since: 2)
        let sealed = ring.freezeAndSnapshot()

        #expect(read.bytes == Data("cdefgh".utf8))
        #expect(read.gap == 0)
        #expect(read.cursor == 8)
        #expect(sealed.bytes == Data("abcdefgh".utf8),
                "draining a mirror may free nothing the terminal seal retains")
    }

    @Test func `counts every byte lost before the oldest retained byte`() {
        let ring = TestOnlyRing(capacity: 4)
        ring.append(Data("abcdefgh".utf8))

        let read = ring.read(since: 0)

        #expect(read.bytes == Data("efgh".utf8))
        #expect(read.gap == 4, "a short mirror must say exactly how short it is")
        #expect(read.cursor == 8)
    }

    @Test(arguments: cursorCases)
    func `answers every cursor boundary in absolute byte coordinates`(_ sample: CursorCase) {
        let ring = TestOnlyRing(capacity: sample.capacity)
        ring.append(sample.accepted)

        let read = ring.read(since: sample.cursor)

        #expect(read.bytes == sample.bytes)
        #expect(read.gap == sample.gap)
        #expect(read.cursor == sample.next)
    }

    @Test func `claims no bytes and no progress after the ring is frozen`() {
        let ring = TestOnlyRing(capacity: 8)
        ring.append(Data("abcdef".utf8))
        _ = ring.freezeAndSnapshot()

        let read = ring.read(since: 2)

        #expect(read.bytes.isEmpty)
        #expect(read.gap == 0)
        #expect(read.cursor == 2, "a frozen ring cannot advance a mirror it did not answer")
    }

    @Test func `a concurrent append is observed whole or not yet observed`() {
        let ring = TestOnlyRing(capacity: 8_192)
        let prefix = Data("prefix".utf8)
        let chunk = Data(repeating: UInt8(ascii: "x"), count: 4_096)
        ring.append(prefix)

        let observed = ReadBox()
        let ready = DispatchSemaphore(value: 0)
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            ready.wait()
            ring.append(chunk)
            group.leave()
        }
        ready.signal()
        observed.store(ring.read(since: 0))
        group.wait()

        let bytes = observed.load()?.bytes
        #expect(bytes == prefix || bytes == prefix + chunk,
                "the reader may race the append, but may not split its chunk")
    }
}
