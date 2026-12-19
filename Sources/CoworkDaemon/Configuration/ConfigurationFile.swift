import CoworkConfig
import CoworkFiles
import CoworkTransport
import CryptoKit
import Darwin
import Foundation

/// `ConfigurationReading` on the file itself: read the bytes, turn them into a
/// document, load the document. Parsed as well as read, because a file that
/// walks and opens but will not load is exactly the edit this exists to catch,
/// and finding that out later would be finding it out after the daemon had
/// already replaced what six sessions are running under.
public struct ConfigurationFile: ConfigurationReading {
  private let path: String
  private let documents: any DocumentReading
  private let loader: any ConfigurationLoading

  public init(
    at path: String,
    documents: any DocumentReading = TOMLDocumentReader(),
    loader: any ConfigurationLoading = V1Loader(),
  ) {
    self.path = path
    self.documents = documents
    self.loader = loader
  }

  public func read() throws(ConfigurationFault) -> any ConfigurationDescribing {
    let text: String
    do {
      text = try trustedText()
    } catch let fault as ConfigurationFault {
      throw fault
    } catch {
      throw ConfigurationFault(path: path, reason: "\(error)")
    }
    let document: [String: ConfigValue]
    do {
      document = try documents.read(text)
    } catch {
      throw ConfigurationFault(path: path, reason: "\(error)")
    }
    switch loader.load(document) {
    case let .loaded(configuration):
      return configuration
    case let .refused(refusals):
      throw ConfigurationFault(
        path: path, reason: refusals.map(\.message).joined(separator: " "),
      )
    }
  }

  /// The bytes as they are now, digested. The same trust checks as a read: a
  /// file that has become somebody else's, or group-writable, is not one whose
  /// content this will vouch for.
  public func digest() async -> String? {
    guard let text = try? trustedText() else { return nil }
    return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  /// The file's identity, size and times, without following a link or
  /// reading a byte.
  public func stamp() async -> FileStamp? {
    var status = stat()
    guard lstat(path, &status) == 0 else { return nil }
    return FileStamp(
      device: Int64(status.st_dev),
      inode: UInt64(status.st_ino),
      size: Int64(status.st_size),
      modified: .seconds(status.st_mtimespec.tv_sec) + .nanoseconds(status.st_mtimespec.tv_nsec),
      changed: .seconds(status.st_ctimespec.tv_sec) + .nanoseconds(status.st_ctimespec.tv_nsec),
    )
  }

  private func trustedText() throws -> String {
    let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard descriptor >= 0 else {
      throw ConfigurationFault(path: path, reason: "could not open configuration: errno \(errno)")
    }
    defer { close(descriptor) }
    var status = stat()
    guard fstat(descriptor, &status) == 0 else { throw POSIXError(.EIO) }
    let reason: String? = if status.st_mode & S_IFMT != S_IFREG {
      "not a regular file"
    } else if status.st_uid != geteuid() {
      "not owned by the running user"
    } else if status.st_mode & 0o022 != 0 {
      "writable by group or other"
    } else if try FilePermissions.hasACL(descriptor) {
      "carries an ACL"
    } else {
      nil
    }
    if let reason {
      throw ConfigurationFault(path: path, reason: reason)
    }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
    guard let text = try String(data: handle.readToEnd() ?? Data(), encoding: .utf8) else {
      throw ConfigurationFault(path: path, reason: "configuration is not UTF-8")
    }
    return text
  }
}
