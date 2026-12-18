import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#launch-refusal-word
extension LaunchRefusal: FailureNaming {
  public var word: FailureWord {
    switch self {
    case let .invocation(inner): inner.word
    case let .environment(inner): inner.word
    case let .toolServers(inner): inner.word
    case let .spawn(inner): inner.word
    case .unwritable: .fault("launch.unwritable")
    case .noSuchRow: .refused("backend.unknown")
    case let .choice(inner): inner.word
    case .executableReplaced: .fault("executable_replaced")
    }
  }

  public var subject: String? {
    switch self {
    case let .invocation(inner): inner.subject
    case let .environment(inner): inner.subject
    case let .toolServers(inner): inner.subject
    case let .spawn(inner): inner.subject
    case let .choice(inner): inner.subject
    case .unwritable, .noSuchRow, .executableReplaced: nil
    }
  }

  public var detail: String? {
    switch self {
    case let .invocation(inner): inner.detail
    case let .environment(inner): inner.detail
    case let .toolServers(inner): inner.detail
    case let .spawn(inner): inner.detail
    case let .unwritable(path, reason): "\(path): \(reason)"
    case let .choice(inner): inner.detail
    case let .noSuchRow(text), let .executableReplaced(text): text
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#launch-refusal-word
