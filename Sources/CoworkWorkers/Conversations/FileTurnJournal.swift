import CoworkTransport
import Darwin
import Foundation

/// Retains the opened regular file; replacement paths and devices never enter the read loop.
actor FileTurnJournal: TurnJournalReading {
  private let file: FileHandle
  private let token: String
  private var offset: UInt64 = 0
  private var latest: SessionTurnResult?
  private var pending = Data()
  private var abandoning = false

  init(path: String, token: String) throws {
    let descriptor = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    guard descriptor >= 0 else { throw SessionDriverFailure.journalUnavailable }
    file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    self.token = token
    var info = stat()
    guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
          info.st_uid == geteuid(), info.st_mode & 0o777 == 0o600
    else {
      throw SessionDriverFailure.journalUnavailable
    }
  }

  func result(turn: Int) throws -> SessionTurnResult? {
    var info = stat()
    guard fstat(file.fileDescriptor, &info) == 0, info.st_size >= offset else {
      throw SessionDriverFailure.journalUnavailable
    }
    guard info.st_size <= SessionWire.bound else { throw SessionDriverFailure.journalOversized }
    let bytes = try file.read(upToCount: Int(info.st_size) - Int(offset)) ?? Data()
    offset += UInt64(bytes.count)
    var result: SessionTurnResult?
    for byte in bytes {
      if byte == 10 {
        if !abandoning, result == nil {
          result = entry(pending, turn: turn)
        }
        pending.removeAll(keepingCapacity: true)
        abandoning = false
      } else if pending.count < 65536, !abandoning {
        pending.append(byte)
      } else {
        pending.removeAll(keepingCapacity: true)
        abandoning = true
      }
    }
    if let result {
      latest = result
    }
    return latest?.turn == turn ? latest : nil
  }

  private func entry(_ bytes: Data, turn: Int) -> SessionTurnResult? {
    guard JSONNesting.isWithinBound(bytes),
          let object = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any],
          object["token"] as? String == token,
          SessionWire.integer(object["turn"]) == turn,
          let outcome = object["outcome"] as? String,
          [
            "succeeded",
            "failed",
          ].contains(outcome) else { return nil }
    return SessionTurnResult(turn: turn, succeeded: outcome == "succeeded")
  }
}
