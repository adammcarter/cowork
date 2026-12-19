import Foundation

/// A tool's picture, as the protocol carries one: a URI and a MIME type, never
/// a character.
///
/// **INLINE, which is the whole reason this ships at all.** `icons[].src` takes
/// a URI, and the obvious reading of that is a URL — an image cowork does not
/// have, served from a host cowork does not control, fetched by a client that
/// may have no network. A `data:` URI carries the drawing itself, so the icon is
/// SVG written in this repository's own source: text a person can read in a
/// diff, no binary asset in the tree, and nothing to fetch.
///
/// Base64 rather than a percent-encoded body, because an SVG is dense in the
/// characters a URI reserves and a hand-escaped one is a URI somebody eventually
/// gets wrong. The drawing stays readable in the source; the encoding happens
/// here, once.
///
/// One grey rather than a light icon and a dark one. The protocol allows a theme
/// per icon and cowork does not know which theme a client renders in — a stroke
/// that reads on both is honest about that, where guessing would be a picture
/// that disappears half the time.
public struct ToolIcon: Equatable, Sendable {
  /// The SVG itself, exactly as its family wrote it.
  public let drawing: String

  public init(drawing: String) {
    self.drawing = drawing
  }

  /// What the protocol carries: `data:image/svg+xml;base64,…`.
  public var source: String {
    "data:\(mimeType);base64,\(Data(drawing.utf8).base64EncodedString())"
  }

  /// Stated rather than left to be sniffed. A `data:` URI carries no file
  /// extension, so a client with no MIME type has only the bytes to go on —
  /// which is the case the field exists for.
  public var mimeType: String {
    "image/svg+xml"
  }

  /// An SVG is every size. Saying so stops a client picking one of a set of
  /// raster sizes that does not exist.
  public var sizes: [String] {
    ["any"]
  }

  /// The one `icons` entry a tool descriptor carries.
  public var entry: JSON {
    [
      "src": .string(source),
      "mimeType": .string(mimeType),
      "sizes": .array(sizes.map(JSON.string)),
    ]
  }
}
