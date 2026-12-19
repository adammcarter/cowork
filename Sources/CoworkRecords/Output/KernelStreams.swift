import Foundation

/// Open descriptors retain the checked inode through spawn; paths are never reopened by the child.
public struct KernelStreams: Sendable, Equatable {
  public let input: FileHandle
  public let output: FileHandle
  public let errors: FileHandle

  public init(input: FileHandle, output: FileHandle, errors: FileHandle) {
    self.input = input
    self.output = output
    self.errors = errors
  }
}
