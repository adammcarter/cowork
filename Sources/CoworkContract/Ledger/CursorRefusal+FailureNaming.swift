import CoworkFailures

extension CursorRefusal: FailureNaming {
  public var word: FailureWord {
    .refused("cursor.invalid")
  }

  public var detail: String? {
    switch self {
    case let .invalid(text): text
    }
  }
}
