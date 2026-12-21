import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#spawn-failure-word
extension SpawnFailure: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .noSuchExecutable: .fault("spawn.no_such_executable")
    case .imageNotAbsolute: .fault("spawn.image_not_absolute")
    case .noSuchDirectory: .fault("spawn.no_such_directory")
    case .nulByte: .fault("spawn.nul_byte")
    case .failed: .fault("spawn.failed")
    }
  }

  public var detail: String? {
    switch self {
    case let .noSuchExecutable(text), let .imageNotAbsolute(text), let .noSuchDirectory(text),
         let .failed(text):
      text
    case .nulByte: nil
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#spawn-failure-word
