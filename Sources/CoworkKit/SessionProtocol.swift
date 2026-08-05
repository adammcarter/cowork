import Foundation

/// `cowork-session-v1` on the wire, written out once.
///
/// The spike proved a held pipe SURVIVES. It proved nothing about where one
/// message ends and the next begins — and a line-reading worker is not a
/// general contract. Embedded newlines, two replies arriving back to back, a
/// partial write, a message larger than the pipe buffer: every one of them is
/// ambiguous on a bare pipe. So the boundary is explicit, and it is a driver's
/// to own rather than a delimiter somebody configured.
///
/// ```
///   to the worker    ONE LINE of JSON per turn, LF-terminated:
///                        {"turn":N,"message":"…"}
///                    the message is a JSON string, so LF, CR and every
///                    control survive escaped and no caller text can collide
///                    with the delimiter
///
///   from the worker  one line appended to $COWORK_TURN_PATH, sealed with the
///                    dispatch's own $COWORK_DECLARE_TOKEN:
///                        {"turn":N,"outcome":"succeeded"|"failed","token":"…"}
///                    its own descriptor, because the order stdout and stderr
///                    become readable can never establish where a turn stopped
/// ```
public enum SessionProtocol {

    /// What the worker said about one turn.
    public struct TurnResult: Equatable, Sendable {
        public let turn: Int
        /// The worker reports an OUTCOME; it never chooses a destination. Only
        /// a successful turn returns the dispatch to the caller, and the
        /// station claims either way (ADR 018 clause 2).
        public let succeeded: Bool
    }

    /// One turn, as the bytes that go on the worker's stdin.
    ///
    /// Hand-written rather than encoded through `JSONEncoder`, for one reason
    /// that is not style: the key ORDER is part of the frame a fixture reads
    /// back, and a dictionary encoder's order is an implementation detail that
    /// would change what every framing test is asserting about.
    ///
    /// The message is NOT put through the display renderer on its way here, and
    /// that runs the opposite way to every other surface in this repo. `list`
    /// and `status` escape caller text precisely so hostile scalars cannot
    /// reorder a row; a reply is not being displayed, it is being handed to a
    /// worker, and escaping it would corrupt the message.
    public static func frame(turn: Int, message: String) -> Data {
        Data(#"{"turn":\#(turn),"message":\#(jsonString(message))}"#.utf8) + Data([0x0A])
    }

    /// Every turn result the journal holds, in the order the worker appended
    /// them, and only the ones sealed with this dispatch's own secret.
    ///
    /// A line cowork cannot parse is skipped rather than faulted: the journal
    /// is append-only and a reader can arrive mid-write, so a half-written last
    /// line is the ordinary case and not damage. It will parse on the next look.
    ///
    /// The token is compared before anything in a line is believed. Every
    /// worker on this machine runs as the same user and the temporary directory
    /// is listable, so the directory mode does not keep a SIBLING out — the
    /// secret is what makes this journal one dispatch wide, exactly as it makes
    /// the declaration channel one dispatch wide.
    public static func results(inJournalAt path: URL, sealedWith token: String)
        -> [TurnResult] {
        guard let bytes = try? Data(contentsOf: path),
              let text = String(data: bytes, encoding: .utf8) else { return [] }
        return text.split(separator: "\n", omittingEmptySubsequences: true).compactMap {
            guard let line = try? JSONSerialization.jsonObject(with: Data($0.utf8)),
                  let fields = line as? [String: Any],
                  let turn = fields["turn"] as? Int,
                  let outcome = fields["outcome"] as? String,
                  let sealed = fields["token"] as? String,
                  sealed == token,
                  outcome == "succeeded" || outcome == "failed"
            else { return nil }
            return TurnResult(turn: turn, succeeded: outcome == "succeeded")
        }
    }

    /// One JSON string, escaping exactly what JSON requires and nothing more.
    ///
    /// The restraint is the point. A build that also escaped, say, RIGHT-TO-LEFT
    /// OVERRIDE would hand the worker a message the caller never wrote — and
    /// the worker has no way to tell cowork's rewriting from the caller's own
    /// bytes.
    private static func jsonString(_ text: String) -> String {
        var encoded = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": encoded += "\\\""
            case "\\": encoded += "\\\\"
            case "\n": encoded += "\\n"
            case "\r": encoded += "\\r"
            case "\t": encoded += "\\t"
            default:
                if scalar.value < 0x20 {
                    encoded += String(format: "\\u%04x", scalar.value)
                } else {
                    encoded.unicodeScalars.append(scalar)
                }
            }
        }
        return encoded + "\""
    }
}
