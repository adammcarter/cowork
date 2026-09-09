import CryptoKit
import Foundation

enum MemoryLedgerSecret {
  static let value = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
}
