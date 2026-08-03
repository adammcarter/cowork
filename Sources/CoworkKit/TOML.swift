import Foundation
import TOML

/// Cowork's configuration format, read by a library that reads TOML for a
/// living.
///
/// This was a hand-written reader, kept small on the argument that every
/// dependency is surface area in a tool that runs other agents against a user's
/// workspace. Review found two real bugs in it inside one pass — escaped quotes
/// inverted every scanner's idea of what was inside a string, and a table could
/// silently overwrite a scalar — which is the argument against hand-rolling a
/// format somebody else already implements correctly. See
/// `decisions-to-audit.md`.
///
/// What survives is the shape the rest of CoworkKit reads: a document of
/// `Value`s. Everything above this line is unchanged by the swap.
public enum CoworkTOML {

    public indirect enum Value: Equatable, Sendable, Decodable {
        case string(String)
        case array([Value])
        case table([String: Value])
        case boolean(Bool)
        case integer(Int)

        public init(from decoder: any Decoder) throws {
            // Ordered narrowest-first: a bool decodes as an integer in some
            // containers, and reading `true` as 1 would hand configuration a
            // value nobody wrote.
            if let single = try? decoder.singleValueContainer() {
                if let value = try? single.decode(Bool.self) { self = .boolean(value); return }
                if let value = try? single.decode(Int.self) { self = .integer(value); return }
                if let value = try? single.decode(String.self) { self = .string(value); return }
                if let value = try? single.decode([Value].self) { self = .array(value); return }
                if let value = try? single.decode([String: Value].self) {
                    self = .table(value)
                    return
                }
            }
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath,
                debugDescription: """
                a value cowork's configuration format does not use — dates, \
                floats and times are real TOML this build does not read, and \
                guessing at one would make a configuration mean something its \
                author never wrote
                """))
        }
    }

    /// Why a document could not be read.
    public enum Malformed: Error, Equatable, Sendable {
        /// Cowork could not open the file. A fault, not a refusal: the contents
        /// are not wrong, they are unavailable.
        case unreadable(path: String)
        /// The file is not the format it claims to be. The detail is the
        /// parser's own, which knows far more about where than cowork does.
        case notTOML(String)
    }

    public static func read(contentsOf path: String) throws(Malformed) -> [String: Value] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            throw .unreadable(path: path)
        }
        return try read(text)
    }

    public static func read(_ text: String) throws(Malformed) -> [String: Value] {
        do {
            return try TOMLDecoder().decode([String: Value].self, from: text)
        } catch {
            throw .notTOML("\(error)")
        }
    }
}

public extension CoworkTOML.Value {
    var string: String? { if case let .string(value) = self { value } else { nil } }
    var boolean: Bool? { if case let .boolean(value) = self { value } else { nil } }
    var integer: Int? { if case let .integer(value) = self { value } else { nil } }
    var table: [String: CoworkTOML.Value]? { if case let .table(value) = self { value } else { nil } }
    var array: [CoworkTOML.Value]? { if case let .array(value) = self { value } else { nil } }

    /// A string array, or nothing — the shape `args`, `workspace_args` and
    /// `profiles` all take. An array holding anything else is not "close
    /// enough"; it is a different value.
    var strings: [String]? {
        guard case let .array(values) = self else { return nil }
        let strings = values.compactMap(\.string)
        return strings.count == values.count ? strings : nil
    }
}
