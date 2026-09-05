/// `[retention]`: how much output is kept. Every ceiling is optional.
public protocol RetentionDescribing: Sendable {
  var liveBytesPerSource: Int? { get }
  var liveBytesTotal: Int? { get }
  var liveMirrorBytesPerSource: Int? { get }
  var liveMirrorBytesTotal: Int? { get }
  var sealedBytesTotal: Int? { get }
}
