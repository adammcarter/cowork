import Foundation

/// A deliberately small TOML reader for cowork's own configuration shape.
///
/// Not a general TOML implementation and not trying to be. Every dependency is
/// surface area in a tool that runs other agents against a user's workspace,
/// and cowork's configuration is a handful of tables of strings, string arrays,
/// booleans and integers — worth a few hundred lines to avoid a supply chain.
///
/// What it reads, because it is all `examples/config.toml` uses: `[table.sub]`
/// headers, `key = "string"`, `key = ["a", "b"]` (including across lines),
/// `key = { k = "v" }`, `key = true`, `key = 1800`, and `#` comments. Anything
/// else is refused by name rather than guessed at — a reader that quietly
/// mis-reads a line it does not understand is worse than one that stops.
public enum TOML {

    public indirect enum Value: Equatable, Sendable {
        case string(String)
        case array([Value])
        case table([String: Value])
        case boolean(Bool)
        case integer(Int)
    }

    /// Why a document could not be read. Every case names where to look:
    /// ADR 005 clause 3 wants errors that name the file, table and key, and a
    /// refusal nobody can act on is barely better than silence.
    public enum Malformed: Error, Equatable, Sendable {
        case unreadable(path: String)
        case unterminatedString(line: String)
        case unclosedTableHeader(line: String)
        case emptyTableName(line: String)
        case valueWithoutKey(line: String)
        case unreadableValue(key: String, value: String)
        case duplicateKey(table: String, key: String)
        case duplicateTable(String)
        case unclosedValue(key: String)
        /// `cli = "x"` and then `[cli.a]`. One of them has to go, and choosing
        /// silently loses whichever the reader saw first.
        case tableOverwritesValue(String)
    }

    public static func read(contentsOf path: String) throws(Malformed) -> [String: Value] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            throw .unreadable(path: path)
        }
        return try read(text)
    }

    public static func read(_ text: String) throws(Malformed) -> [String: Value] {
        var root: [String: Value] = [:]
        var path: [String] = []
        var seenTables = Set<String>()
        // An array or inline table may span lines — valid TOML, and the natural
        // way to write a long argv. Joining continuations here keeps the rest of
        // the reader line-shaped.
        var pendingKey: String?
        var pending = ""

        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = try strip(String(raw))

            if let key = pendingKey {
                pending += " " + line
                guard isBalanced(pending) else { continue }
                try insert(try value(of: pending, for: key), key, at: path, into: &root)
                pendingKey = nil
                pending = ""
                continue
            }

            if line.isEmpty { continue }

            if line.hasPrefix("[") {
                guard line.hasSuffix("]") else { throw .unclosedTableHeader(line: line) }
                let name = String(line.dropFirst().dropLast())
                let components = name.split(separator: ".").map {
                    $0.trimmingCharacters(in: CharacterSet(charactersIn: " \""))
                }
                guard !components.isEmpty, !components.contains(where: \.isEmpty) else {
                    throw .emptyTableName(line: line)
                }
                // Clause 3: a duplicate table is an error, never a merge. Two
                // declarations of one table means the file says two things and
                // the reader picks one, which is a decision nobody made.
                guard seenTables.insert(components.joined(separator: ".")).inserted else {
                    throw .duplicateTable(components.joined(separator: "."))
                }
                path = components
                continue
            }

            guard let equals = line.firstIndex(of: "=") else {
                throw .valueWithoutKey(line: line)
            }
            let key = String(line[line.startIndex..<equals]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { throw .valueWithoutKey(line: line) }
            line = String(line[line.index(after: equals)...]).trimmingCharacters(in: .whitespaces)

            if !isBalanced(line) {
                pendingKey = key
                pending = line
                continue
            }
            try insert(try value(of: line, for: key), key, at: path, into: &root)
        }

        guard let unfinished = pendingKey else { return root }
        throw .unclosedValue(key: unfinished)
    }

    // MARK: Reading one value

    private static func value(of text: String, for key: String) throws(Malformed) -> Value {
        let text = text.trimmingCharacters(in: .whitespaces)

        if text.hasPrefix("\"") {
            guard text.count >= 2, text.hasSuffix("\"") else {
                throw .unterminatedString(line: text)
            }
            // `\"` and `\\` are the only escapes cowork's configuration needs;
            // leaving them literal would put a backslash into an argv the
            // author did not write.
            return .string(String(text.dropFirst().dropLast())
                .replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\\\", with: "\\"))
        }
        if text == "true" { return .boolean(true) }
        if text == "false" { return .boolean(false) }
        if let number = Int(text) { return .integer(number) }

        if text.hasPrefix("["), text.hasSuffix("]") {
            var values: [Value] = []
            for element in try elements(of: String(text.dropFirst().dropLast())) {
                values.append(try value(of: element, for: key))
            }
            return .array(values)
        }
        if text.hasPrefix("{"), text.hasSuffix("}") {
            var table: [String: Value] = [:]
            for entry in try elements(of: String(text.dropFirst().dropLast())) {
                guard let equals = entry.firstIndex(of: "=") else {
                    throw .unreadableValue(key: key, value: entry)
                }
                let name = String(entry[entry.startIndex..<equals])
                    .trimmingCharacters(in: .whitespaces)
                let read = try value(of: String(entry[entry.index(after: equals)...]), for: name)
                guard table.updateValue(read, forKey: name) == nil else {
                    throw .duplicateKey(table: key, key: name)
                }
            }
            return .table(table)
        }

        // Dates, floats, bare keys, multi-line strings: all real TOML this
        // reader does not do. Refused by name, because guessing here is how a
        // configuration means something its author never wrote.
        throw .unreadableValue(key: key, value: text)
    }

    /// Split on commas that are not inside a string, a nested array, or a
    /// nested inline table. Trailing commas are allowed, as TOML allows them.
    private static func elements(of text: String) throws(Malformed) -> [String] {
        var elements: [String] = []
        var current = ""
        var depth = 0
        var inString = false
        var escaped = false

        for character in text {
            defer { escaped = inString && character == "\\" && !escaped }
            if character == "\"", !escaped { inString.toggle() }
            if !inString {
                if character == "[" || character == "{" { depth += 1 }
                if character == "]" || character == "}" { depth -= 1 }
                if character == ",", depth == 0 {
                    elements.append(current.trimmingCharacters(in: .whitespaces))
                    current = ""
                    continue
                }
            }
            current.append(character)
        }
        let last = current.trimmingCharacters(in: .whitespaces)
        if !last.isEmpty { elements.append(last) }
        return elements.filter { !$0.isEmpty }
    }

    // MARK: Lines

    /// Remove a trailing comment, but only one that is actually a comment: a
    /// `#` inside a string is a character the author wrote.
    private static func strip(_ line: String) throws(Malformed) -> String {
        var result = ""
        var inString = false
        var escaped = false
        for character in line {
            defer { escaped = inString && character == "\\" && !escaped }
            if character == "\"", !escaped { inString.toggle() }
            if character == "#", !inString { break }
            result.append(character)
        }
        guard !inString else { throw .unterminatedString(line: line) }
        return result.trimmingCharacters(in: .whitespaces)
    }

    private static func isBalanced(_ text: String) -> Bool {
        var depth = 0
        var inString = false
        var escaped = false
        for character in text {
            defer { escaped = inString && character == "\\" && !escaped }
            if character == "\"", !escaped { inString.toggle() }
            guard !inString else { continue }
            if character == "[" || character == "{" { depth += 1 }
            if character == "]" || character == "}" { depth -= 1 }
        }
        return depth == 0 && !inString
    }

    private static func insert(
        _ value: Value,
        _ key: String,
        at path: [String],
        into root: inout [String: Value]
    ) throws(Malformed) {
        guard let head = path.first else {
            guard root.updateValue(value, forKey: key) == nil else {
                throw .duplicateKey(table: "", key: key)
            }
            return
        }
        var nested: [String: Value] = [:]
        switch root[head] {
        case let .table(existing)?: nested = existing
        case .some: throw .tableOverwritesValue(head)
        case nil: break
        }
        try insert(value, key, at: Array(path.dropFirst()), into: &nested)
        root[head] = .table(nested)
    }
}

public extension TOML.Value {
    var string: String? { if case let .string(value) = self { value } else { nil } }
    var boolean: Bool? { if case let .boolean(value) = self { value } else { nil } }
    var integer: Int? { if case let .integer(value) = self { value } else { nil } }
    var table: [String: TOML.Value]? { if case let .table(value) = self { value } else { nil } }
    var array: [TOML.Value]? { if case let .array(value) = self { value } else { nil } }

    /// A string array, or nothing — the shape `args`, `workspace_args` and
    /// `profiles` all take. An array holding anything else is not "close
    /// enough"; it is a different value.
    var strings: [String]? {
        guard case let .array(values) = self else { return nil }
        let strings = values.compactMap(\.string)
        return strings.count == values.count ? strings : nil
    }
}
