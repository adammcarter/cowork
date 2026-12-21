import CoworkContract
import CoworkToolKit
import Foundation

// @use-case:tools.sdk-session.a-transcript-address-offers-completions#suggestions
extension TranscriptResources {
  /// Suggestions for the transcript template's two arguments: a channel from
  /// the two streams, a dispatch id from one page of this session's
  /// dispatches. What the client typed is only compared, case-sensitively, as
  /// a prefix; it is never part of the answer.
  func complete(template: String, argument: String, typed: String) async -> JSON {
    guard template == Self.uriTemplate else { return Self.suggesting([], whole: true) }
    switch argument {
    case "channel":
      let channels = [WorkerStream.stdout, .stderr].map(\.rawValue)
      return Self.suggesting(channels.filter { $0.hasPrefix(typed) }, whole: true)
    case "id":
      return await dispatchIDs(startingWith: typed)
    default:
      return Self.suggesting([], whole: true)
    }
  }

  /// The first page of the listing resources/list reads, and no other. A page
  /// with more past it, or with records the daemon could not read, is not
  /// every match there is.
  private func dispatchIDs(startingWith typed: String) async -> JSON {
    let answer = try? await daemon.call(.list(
      request: UUID().uuidString,
      filter: LedgerFilter(session: session),
      token: nil,
      offset: nil,
      limit: Self.mostSuggested,
    ))
    guard case let .listed(_, records, nextOffset, refusals)? = answer else {
      return Self.suggesting([], whole: true)
    }
    let matches = records.map(\.id.value).filter { $0.hasPrefix(typed) }
    return Self.suggesting(
      Array(matches.prefix(Self.mostSuggested)),
      whole: nextOffset == nil && refusals.isEmpty && matches.count <= Self.mostSuggested,
    )
  }

  /// The most values one completion may carry.
  private static let mostSuggested = 100

  /// A completion's `total` is given only when `values` is every match.
  private static func suggesting(_ values: [String], whole: Bool) -> JSON {
    var completion: [String: JSON] = [
      "values": .array(values.map(JSON.string)),
      "hasMore": .bool(!whole),
    ]
    if whole {
      completion["total"] = .integer(Int64(values.count))
    }
    return .object(completion)
  }
}

// @use-case:end tools.sdk-session.a-transcript-address-offers-completions#suggestions
