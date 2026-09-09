import CoworkFiles
import Foundation

/// Reads the sealed generation named by legacy record.json, never a guessed native path.
public struct FileLegacyOutputReader: LegacyOutputReading {
  public let root: URL
  public init(root: URL) {
    self.root = root
  }

  public func read(_ stream: WorkerStream, of id: DispatchID) async throws -> Data {
    guard id.isLegacy else { throw failure(id, "not a legacy id") }
    let directory = root.appending(path: id.value)
    guard let record = try TrustedRecordFile(
      url: directory.appending(path: "record.json"),
      inspecting: KernelFileStatus(),
      privateParent: false,
    ).read(maximumBytes: 1024 * 1024) else { throw failure(id, "record missing") }
    let capture = try JSONDecoder().decode(LegacyCaptureReference.self, from: record)
    guard capture.captureState == "sealed", let generation = capture.captureDetail else {
      throw failure(id, "legacy output unavailable: \(capture.captureState ?? "unrecorded")")
    }
    guard !generation.isEmpty, !generation.contains("/"), !generation.contains("\u{0}"),
          generation != ".", generation != ".." else { throw failure(id, "invalid generation") }
    guard let bytes = try TrustedRecordFile(
      url: directory.appending(path: "output").appending(path: generation),
      inspecting: KernelFileStatus(),
      privateParent: false,
    ).read(maximumBytes: 128 * 1024 * 1024) else { throw failure(id, "legacy generation missing") }
    return try extract(bytes, stream: stream, id: id, generation: generation)
  }

  private func extract(
    _ bytes: Data,
    stream: WorkerStream,
    id: DispatchID,
    generation: String,
  ) throws -> Data {
    let magic = Data("cowork-output-1\n".utf8)
    guard bytes.starts(with: magic),
          let newline = bytes.dropFirst(magic.count).firstIndex(of: 10),
          let length = Int(String(decoding: bytes[magic.count ..< newline], as: UTF8.self)),
          length > 0, length <= 65536, bytes.count - newline - 1 >= length
    else { throw failure(id, "invalid legacy generation header") }
    let start = newline + 1
    let manifest = try JSONDecoder().decode(
      LegacyOutputManifest.self, from: bytes[start ..< start + length],
    )
    guard (1 ... 3).contains(manifest.version), manifest.dispatch == id.value,
          manifest.generation == generation else { throw failure(id, "legacy generation mismatch") }
    let payload = start + length
    for extent in [manifest.stdout, manifest.stderr] {
      guard extent.offset >= 0, extent.length >= 0, extent.offset <= bytes.count - payload,
            extent.length <= bytes.count - payload - extent.offset
      else { throw failure(id, "invalid legacy output extent") }
    }
    let extent = stream == .stdout ? manifest.stdout : manifest.stderr
    return bytes.subdata(in: payload + extent.offset ..< payload + extent.offset + extent.length)
  }

  private func failure(_ id: DispatchID, _ reason: String) -> RecordStoreFailure {
    .unreadable(id, reason)
  }
}
