import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#socket-refusal-word
extension SocketRefusal: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .pathTooLongForASocket: .fault("socket.path_too_long")
    case .theDirectoryIsNotOurs: .fault("socket.directory_not_ours")
    case .couldNotMakeTheDirectory: .fault("socket.directory_unmakeable")
    case .couldNotTakeTheAddress: .fault("socket.address_untaken")
    case .couldNotAccept: .fault("socket.accept_failed")
    case .theAdmissionQueueIsFull: .fault("socket.admission_full")
    case .connectionRefused: .fault("socket.connection_refused")
    }
  }

  public var detail: String? {
    description
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#socket-refusal-word
