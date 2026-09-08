enum RPCReply {
  static func result(_ value: JSON, id: JSON) -> JSON {
    ["jsonrpc": "2.0", "id": id, "result": value]
  }

  static func error(_ code: Int64, _ message: String, id: JSON = .null) -> JSON {
    [
      "jsonrpc": "2.0",
      "id": id,
      "error": ["code": .integer(code), "message": .string(Excerpt.of(message))],
    ]
  }
}
