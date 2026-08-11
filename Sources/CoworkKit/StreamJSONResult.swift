import Foundation

/// The verified terminal object of a stream-json worker.
///
/// Its initialiser is intentionally private to this file. The parser is the
/// only path by which captured bytes may become declaration evidence — the
/// same firewall `VerifiedWorkerDeclaration` holds for the declaration
/// channel. A backend that decoded stdout-shaped JSON itself cannot reach a
/// terminal verdict wearing a result's clothes.
public struct VerifiedStreamJSONResult: Equatable, Sendable {
    public let isError: Bool
    public let subtype: String
    public let result: String?
    public let errors: [String]
    public let sessionID: String?

    /// `fileprivate`, which is the entire mechanism. Swift's access control is
    /// file-scoped, so this is reachable from `StreamJSONResult.parsing` below
    /// and from nothing else in the module — including a future backend.
    fileprivate init(isError: Bool, subtype: String, result: String?, errors: [String],
                     sessionID: String?) {
        self.isError = isError
        self.subtype = subtype
        self.result = result
        self.errors = errors
        self.sessionID = sessionID
    }
}

/// The only parser door from captured stdout to a verified stream result.
///
/// Scans the captured stdout **tail-first** for the last complete line that
/// parses as a JSON object with `type == "result"`. Malformed and partial
/// lines are skipped, not fatal: a progress frame, a truncated write, or an
/// earlier result the worker later corrected must not decide the ending.
public enum StreamJSONResult {
    public static func parsing(_ stdout: Data) -> VerifiedStreamJSONResult? {
        let text = String(decoding: stdout, as: UTF8.self)
        // Split on all newline scalars and walk from the end. This removes the
        // carriage return from CRLF frames before they reach the JSON parser.
        for line in text.split(omittingEmptySubsequences: true,
                               whereSeparator: \.isNewline).reversed() {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)),
                  let table = object as? [String: Any],
                  table["type"] as? String == "result",
                  let isError = table["is_error"] as? Bool,
                  let subtype = table["subtype"] as? String else {
                continue
            }
            // `result` is OPTIONAL and deliberately so: an error final line has
            // no `result` field at all, and inventing an empty string would
            // pretend an answer existed. Only a present JSON string counts.
            let result = table["result"] as? String
            let errors: [String]
            if let listed = table["errors"] as? [String] {
                errors = listed
            } else if let listed = table["errors"] as? [Any] {
                errors = listed.compactMap { $0 as? String }
            } else {
                errors = []
            }
            let sessionID = table["session_id"] as? String
            return VerifiedStreamJSONResult(isError: isError, subtype: subtype,
                                            result: result, errors: errors,
                                            sessionID: sessionID)
        }
        return nil
    }
}
