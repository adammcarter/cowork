import CryptoKit
import Darwin
import Foundation

/// Atomic exclusive publication gives every connection and successor the same private key.
struct LedgerSecret {
  let root: URL
  func read() throws -> Data {
    let target = root.appending(path: ".ledger-secret")
    if !FileManager.default.fileExists(atPath: target.path) {
      let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
      do { try AtomicRecordFile(url: target).write(key, exclusively: true, durable: true)
      } catch CocoaError.fileWriteFileExists {}
    }
    let handle = try OutputFile(url: target).open()
    defer { try? handle.close() }
    var status = stat()
    guard fstat(handle.fileDescriptor, &status) == 0, status.st_mode & 0o777 == 0o600,
          let key = try handle.read(upToCount: 33),
          key.count == 32 else { throw POSIXError(.EPERM) }
    return key
  }
}
