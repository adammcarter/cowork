@testable import CoworkKit
import Foundation
import Testing

/// The one fact an age rule needs, written down where it survives the process
/// that wrote it.
///
/// ```
///   THERE IS NO CLOCK        was true, and it is what the seal COUNTER was
///                            for. A counter orders generations and cannot
///                            establish elapsed age, so "older than ninety
///                            days" had nothing to ask.
///
///   sealed_at_unix_seconds   is what it asks now. In the manifest, beside the
///                            order, at VERSION 3 — the bump IS the scope, so
///                            a reader holding a version 2 knows the absence is
///                            a fact about the build that wrote it rather than
///                            damage.
/// ```
///
/// Asserted against the FILE rather than against a decoded value, because the
/// manifest is a durable format: a build that recorded the time under a
/// different name would still round-trip through its own decoder perfectly, and
/// every other reader of that file — including these journeys — would find
/// nothing there.
@Suite
struct ASealRecordsWhenItHappenedTests {

    /// A root of its own, thrown away with the test.
    private func root() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("seal-time-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func captured(_ text: String) -> CapturedOutput {
        let bytes = Data(text.utf8)
        let source = CapturedSource(bytes: bytes, bytesRead: UInt64(bytes.count),
                                    bytesEvicted: 0, ending: .eof)
        let silence = CapturedSource(bytes: Data(), bytesRead: 0, bytesEvicted: 0, ending: .eof)
        return CapturedOutput(standardOutput: source, standardError: silence)
    }

    /// Seal one generation and hand back the manifest exactly as it sits in the
    /// file — JSON, not this build's `Manifest`.
    private func sealedManifest() throws -> [String: Any] {
        let root = try root()
        let id = DispatchID(value: "d_\(UUID().uuidString)")
        let state = OutputGeneration.seal(captured("a seal has a moment"), of: id,
                                          under: root, ceiling: 1 << 30)
        guard case let .sealed(generation) = state else {
            throw SealFault.notSealed("\(state)")
        }
        let file = OutputGeneration.directory(of: id, under: root)
            .appendingPathComponent(generation)

        // The generation's own first line, spelled out here rather than
        // borrowed from the code under test.
        let magic = Data("cowork-output-1\n".utf8)
        let bytes = try Data(contentsOf: file)
        guard bytes.prefix(magic.count) == magic else { throw SealFault.notAGeneration }
        let rest = bytes.dropFirst(magic.count)
        guard let newline = rest.firstIndex(of: UInt8(ascii: "\n")),
              let length = Int(String(decoding: rest[rest.startIndex..<newline], as: UTF8.self)),
              let manifest = try JSONSerialization.jsonObject(
                  with: Data(bytes[(newline + 1)..<(newline + 1 + length)])) as? [String: Any]
        else {
            throw SealFault.noManifest
        }
        return manifest
    }

    enum SealFault: Error, CustomStringConvertible {
        case notSealed(String)
        case notAGeneration
        case noManifest

        var description: String {
            switch self {
            case let .notSealed(state): "the seal did not produce a generation: \(state)"
            case .notAGeneration: "what was sealed is not a generation file"
            case .noManifest: "the generation carries no readable manifest"
            }
        }
    }

    @Test func `a sealed generation says it is a version three manifest`() throws {
        let manifest = try sealedManifest()
        #expect(manifest["version"] as? Int == versionThatCarriesASealTime, """
        the manifest is version \(manifest["version"] ?? "absent"). the version is the scope of \
        the shape: a reader that finds a seal time under an older version cannot tell a build \
        that recorded one from a build that did not.
        """)
    }

    @Test func `a seal records the second it happened`() throws {
        let before = Int(Date().timeIntervalSince1970)
        let manifest = try sealedManifest()
        let after = Int(Date().timeIntervalSince1970)

        let recorded = try #require(manifest["sealed_at_unix_seconds"] as? Int, """
        the manifest carries no `sealed_at_unix_seconds`, so nothing cowork wrote down says \
        when this generation was sealed and "older than ninety days" has nothing to ask. what \
        it does carry: \(manifest.keys.sorted())
        """)
        #expect(recorded >= before && recorded <= after, """
        the seal recorded \(recorded), and it happened between \(before) and \(after). a seal \
        time that is not the seal's own moment is a number the sweep will act on and nobody \
        took.
        """)
    }

    /// The version at which a manifest carries a seal time.
    ///
    /// A literal rather than `OutputGeneration.currentVersion`, which would let
    /// a build that bumped the version and recorded nothing pass both tests
    /// above.
    private var versionThatCarriesASealTime: Int { 3 }
}
