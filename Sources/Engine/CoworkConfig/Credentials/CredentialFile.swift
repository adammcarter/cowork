import CoworkFiles
import Darwin
import Foundation

/// The `.env` beside the configuration, read only when it is trusted.
///
/// Trusted means: owned by the running user, a regular file reached without
/// following a link, mode 0400 or 0600 exactly, and not the configuration
/// file's own inode. 0700 is not trusted: an executable secrets file is a
/// mistake worth refusing. Size and grammar are judged after trust.
///
/// Grammar: `NAME=value` per line, the whole rest of the line as value; blank
/// lines and `#` comments skipped; an `export ` prefix allowed. One malformed
/// line makes the whole file malformed, so nothing above it resolves either.
public struct CredentialFile: CredentialSource {
  public static let filename = ".env"
  /// 65,536 raw bytes inclusive.
  public static let ceilingBytes = 65536

  public let path: String
  /// The configuration file's own path, which the credential file may not be.
  private let configurationPath: String

  public init(besides configurationPath: String) {
    self.configurationPath = configurationPath
    path = URL(filePath: configurationPath).deletingLastPathComponent()
      .appending(path: Self.filename).path
  }

  public func value(for reference: CredentialReference) throws(CredentialSourceFault) -> String? {
    guard let entries = try load() else { return nil }
    return entries[reference.variable]
  }

  /// Every assignment in the file, or nil when there is no file at all.
  func load() throws(CredentialSourceFault) -> [String: String]? {
    let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard descriptor >= 0 else {
      if errno == ENOENT {
        return nil
      }
      if errno == ELOOP {
        throw .untrusted(path: path, reason: "a symlink")
      }
      throw .unreadable(path: path, reason: String(cString: strerror(errno)))
    }
    defer { close(descriptor) }
    try trust(descriptor)
    var status = stat()
    guard fstat(descriptor, &status) == 0 else {
      throw .unreadable(path: path, reason: String(cString: strerror(errno)))
    }
    let size = Int(status.st_size)
    if size > Self.ceilingBytes {
      throw .tooLarge(path: path, bytes: size, ceiling: Self.ceilingBytes)
    }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
    let data: Data
    do {
      // Stat is only a snapshot: the file may grow before or during the read.
      // One sentinel byte detects overflow without allocating the whole file.
      data = try handle.read(upToCount: Self.ceilingBytes + 1) ?? Data()
    } catch {
      throw .unreadable(path: path, reason: "\(error)")
    }
    guard data.count <= Self.ceilingBytes else {
      throw .tooLarge(path: path, bytes: data.count, ceiling: Self.ceilingBytes)
    }
    return try Self.parse(data, at: path)
  }

  private func trust(_ descriptor: Int32) throws(CredentialSourceFault) {
    var status = stat()
    guard fstat(descriptor, &status) == 0 else {
      throw .unreadable(path: path, reason: String(cString: strerror(errno)))
    }
    guard (status.st_mode & S_IFMT) == S_IFREG else {
      throw .untrusted(path: path, reason: "not a regular file")
    }
    guard status.st_uid == geteuid() else {
      throw .untrusted(path: path, reason: "not owned by the running user")
    }
    let mode = status.st_mode & 0o777
    guard mode == 0o600 || mode == 0o400 else {
      throw .untrusted(
        path: path,
        reason: String(format: "mode %04o; only 0600 and 0400 are trusted", mode),
      )
    }
    do {
      if try FilePermissions.hasACL(descriptor) {
        throw CredentialSourceFault.untrusted(path: path, reason: "carries an ACL")
      }
    } catch let fault as CredentialSourceFault { throw fault } catch {
      throw .unreadable(path: path, reason: "could not inspect ACL: \(error)")
    }
    var own = stat()
    if stat(configurationPath, &own) == 0, own.st_dev == status.st_dev,
       own.st_ino == status.st_ino
    {
      throw .untrusted(path: path, reason: "it is the configuration file itself")
    }
  }

  /// Line by line, where a line break is anything `Character.isNewline` says
  /// it is — `\n`, `\r\n`, `\r` and the Unicode separators — so a CRLF file
  /// reads the same as an LF one. Every character after the first equals sign
  /// is value.
  static func parse(
    _ data: Data,
    at path: String,
  ) throws(CredentialSourceFault) -> [String: String] {
    // A leading byte-order mark is not part of the first name.
    let text = String(decoding: data, as: UTF8.self).trimmingPrefix("\u{FEFF}")
    var entries: [String: String] = [:]
    let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    for (index, line) in lines.enumerated() {
      let number = index + 1
      let trimmed = line.drop { $0 == " " || $0 == "\t" }
      if trimmed.isEmpty || trimmed.hasPrefix("#") {
        continue
      }
      var assignment = trimmed
      if assignment.hasPrefix("export ") {
        assignment = assignment.dropFirst(7).drop { $0 == " " }
      }
      guard let equals = assignment.firstIndex(of: "=") else {
        throw .malformed(path: path, line: number, fault: "no equals sign")
      }
      let name = assignment[..<equals]
      guard let first = name.first, first.isUppercase || first == "_",
            name.allSatisfy({ ($0.isUppercase && $0.isLetter) || $0.isNumber || $0 == "_" })
      else {
        throw .malformed(path: path, line: number, fault: "the name is not UPPER_SNAKE_CASE")
      }
      entries[String(name)] = String(assignment[assignment.index(after: equals)...])
    }
    return entries
  }
}
