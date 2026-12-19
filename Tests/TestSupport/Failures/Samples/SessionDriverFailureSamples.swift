import CoworkFailures
import CoworkWorkers

/// Every case of SessionDriverFailure, built with a detail.
package enum SessionDriverFailureSamples: FailureSampling {
  package enum Kind: String, CaseIterable, Sendable {
    case journalUnavailable, journalOversized, frameOversized, invalidFrame, incompatibleVersion,
         invalidSession, remoteError, inputUnavailable
  }

  package static func kind(of failure: SessionDriverFailure) -> Kind {
    switch failure {
    case .journalUnavailable: .journalUnavailable
    case .journalOversized: .journalOversized
    case .frameOversized: .frameOversized
    case .invalidFrame: .invalidFrame
    case .incompatibleVersion: .incompatibleVersion
    case .invalidSession: .invalidSession
    case .remoteError: .remoteError
    case .inputUnavailable: .inputUnavailable
    }
  }

  package static func sample(
    _ kind: Kind,
    detail: String,
  ) -> SessionDriverFailure {
    switch kind {
    case .journalUnavailable: .journalUnavailable
    case .journalOversized: .journalOversized
    case .frameOversized: .frameOversized
    case .invalidFrame: .invalidFrame
    case .incompatibleVersion: .incompatibleVersion
    case .invalidSession: .invalidSession
    case .remoteError: .remoteError
    case .inputUnavailable: .inputUnavailable
    }
  }
}
