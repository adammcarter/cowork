import CoworkFailures
import CoworkTransport

/// Every case of FramingRefusal, built with a detail.
public enum FramingRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case aLineTooLongToBeAMessage, bytesThatAreNotText, notSomethingCoworkSays
  }

  public static func kind(of failure: FramingRefusal) -> Kind {
    switch failure {
    case .aLineTooLongToBeAMessage: .aLineTooLongToBeAMessage
    case .bytesThatAreNotText: .bytesThatAreNotText
    case .notSomethingCoworkSays: .notSomethingCoworkSays
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> FramingRefusal {
    switch kind {
    case .aLineTooLongToBeAMessage: .aLineTooLongToBeAMessage(bytes: 1)
    case .bytesThatAreNotText: .bytesThatAreNotText(bytes: 1)
    case .notSomethingCoworkSays: .notSomethingCoworkSays(detail)
    }
  }
}
