import CoworkKit
import Foundation
import Testing

/// The terminal object a stream-json worker prints after its progress lines.
@Suite
struct StreamJSONResultTests {
    private func parse(_ text: String) throws -> VerifiedStreamJSONResult {
        try #require(StreamJSONResult.parsing(Data(text.utf8)))
    }

    @Test func `reads a successful final result`() throws {
        let result = try parse(#"""
        {"type":"system","message":"progress"}
{"type":"result","subtype":"success","is_error":false,"result":"banana","session_id":"session-7"}
"""#)

        #expect(result.isError == false)
        #expect(result.subtype == "success")
        #expect(result.result == "banana")
        #expect(result.errors == [])
        #expect(result.sessionID == "session-7")
    }

    @Test func `reads a result frame terminated with CRLF`() throws {
        let result = try parse(
            "{\"type\":\"system\",\"message\":\"progress\"}\r\n" +
            "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"crlf\"}\r\n"
        )

        #expect(result.result == "crlf")
    }

    @Test func `reads a result frame with one trailing carriage return`() throws {
        let result = try parse(
            "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"trailing-carriage-return\"}\r"
        )

        #expect(result.result == "trailing-carriage-return")
    }

    @Test func `the final CRLF result wins in a mixed newline stream`() throws {
        let result = try parse(
            "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"old\"}\n" +
            "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"mixed-final\"}\r\n"
        )

        #expect(result.result == "mixed-final")
    }

    @Test func `reads an error result that has no result field`() throws {
        let result = try parse(#"""
        {"type":"result","subtype":"error_max_budget_usd","is_error":true,"errors":["Reached maximum budget ($0.00001)"],"session_id":"session-8"}
"""#)

        #expect(result.isError == true)
        #expect(result.subtype == "error_max_budget_usd")
        #expect(result.result == nil, "an absent answer must stay absent")
        #expect(result.errors == ["Reached maximum budget ($0.00001)"])
        #expect(result.sessionID == "session-8")
    }

    @Test func `the final parseable result wins over earlier and malformed lines`() throws {
        let result = try parse(#"""
        {"type":"result","subtype":"success","is_error":false,"result":"old"}
{"type":"result","is_error":
not-json
{"type":"result","subtype":"success","is_error":false,"result":"new","session_id":"last"}
"""#)

        #expect(result.result == "new")
        #expect(result.sessionID == "last")
    }

    @Test func `returns no verified result when stdout has no complete result object`() {
        #expect(StreamJSONResult.parsing(Data(#"""
        {"type":"assistant","text":"plain output"}
        {"type":"result","is_error":false
        """#.utf8)) == nil)
    }

    @Test func `a complete non-result frame cannot become a declaration`() {
        #expect(StreamJSONResult.parsing(Data(#"""
        {"type":"assistant","is_error":false,"subtype":"success","result":"impostor answer","session_id":"impostor-session"}
        """#.utf8)) == nil)
    }

    @Test func `a trailing complete non-result frame cannot displace a verified result`() throws {
        let result = try parse(#"""
        {"type":"result","subtype":"success","is_error":false,"result":"genuine answer","session_id":"genuine-session"}
        {"type":"assistant","subtype":"success","is_error":false,"result":"impostor answer","session_id":"impostor-session"}
        """#)

        #expect(result.isError == false)
        #expect(result.subtype == "success")
        #expect(result.result == "genuine answer")
        #expect(result.sessionID == "genuine-session")
    }
}
