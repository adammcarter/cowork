/// `[cli.<id>.session]`: a long-lived worker that takes turns.
public protocol SessionDescribing: Sendable {
  var protocolName: SessionProtocol { get }
  var args: [String] { get }
  var resumeArgs: [String]? { get }
  var driver: String? { get }
  var turnSeconds: Int? { get }
  var inputWaitSeconds: Int? { get }
  var totalSeconds: Int? { get }
}
