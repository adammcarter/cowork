import CoworkToolKit
import MCP
import Testing
@testable import CoworkMCP

/// The bridge between cowork's JSON and the SDK's Value is plumbing: no use case
/// promises it, so no marker ties it to one. What it must never do is change a
/// value on the way across, in either direction.
struct EveryJSONValueCrossesTheSDKBoundaryUnchangedTests {
  @Test(arguments: zip(Self.coworkValues, Self.sdkValues))
  func `each cowork value becomes the matching SDK value`(json: JSON, value: Value) {
    #expect(Value(json: json) == value)
  }

  @Test(arguments: zip(Self.coworkValues, Self.sdkValues))
  func `each SDK value comes back as the matching cowork value`(json: JSON, value: Value) {
    #expect(JSON(value: value) == json)
  }

  @Test(arguments: Self.coworkValues)
  func `a cowork value survives the round trip`(json: JSON) {
    #expect(JSON(value: Value(json: json)) == json)
  }

  @Test(arguments: Self.sdkValues)
  func `an SDK value survives the round trip`(value: Value) {
    #expect(Value(json: JSON(value: value)) == value)
  }

  @Test(arguments: Self.awkwardDoubles)
  func `a double keeps its exact bits both ways`(number: Double) {
    let across = Value(json: .number(number))
    guard case let .double(sdkNumber) = across else {
      Issue.record("\(number) crossed as \(across), not a double")
      return
    }
    #expect(sdkNumber.bitPattern == number.bitPattern)

    guard case let .number(back) = JSON(value: across) else {
      Issue.record("\(number) came back as something other than a number")
      return
    }
    #expect(back.bitPattern == number.bitPattern)
  }

  @Test(arguments: [Int64.max, Int64.min, 9_007_199_254_740_993, -9_007_199_254_740_993])
  func `an integer past a double's exact range stays exact`(integer: Int64) {
    #expect(Value(json: .integer(integer)) == .int(Int(integer)))
    #expect(JSON(value: .int(Int(integer))) == .integer(integer))
  }

  @Test(arguments: ["", "already framed \u{2068}x\u{2069}"])
  func `a display string leaves as the plain string it already encodes as`(text: String) {
    let across = Value(json: .display(text))

    #expect(across == .string(text))
    #expect(JSON(value: across) == .string(text))
  }

  @Test
  func `every key of a wide object survives, whatever order it was built in`() throws {
    let keys = (0 ..< 200).map { "key-\($0)" }
    let forwards = JSON.object(Dictionary(uniqueKeysWithValues: keys.map { ($0, JSON.string($0)) }))
    let backwards = JSON.object(
      Dictionary(uniqueKeysWithValues: keys.reversed().map { ($0, JSON.string($0)) }),
    )

    let crossed = JSON(value: Value(json: backwards))

    #expect(crossed == forwards)
    #expect(try crossed.bytes() == forwards.bytes())
  }

  @Test
  func `a deeply nested value crosses without losing a level`() {
    let deep = (0 ..< 256).reduce(JSON.integer(7)) { inner, depth in
      depth.isMultiple(of: 2) ? .array([inner]) : .object(["level": inner])
    }

    #expect(JSON(value: Value(json: deep)) == deep)
  }
}

private extension EveryJSONValueCrossesTheSDKBoundaryUnchangedTests {
  /// Index for index, each cowork value and the SDK value it must become.
  static let coworkValues: [JSON] = [
    .null,
    .bool(true),
    .bool(false),
    .integer(0),
    .integer(-1),
    .integer(Int64.max),
    .integer(Int64.min),
    .number(1.5),
    .number(2.0),
    .number(-0.0),
    .number(Double.greatestFiniteMagnitude),
    .number(Double.leastNonzeroMagnitude),
    .string(""),
    .string("plain"),
    .string("e\u{301} \u{1F30D} \u{05D0}\u{05D1} \u{0} \"quoted\" \\ /"),
    .array([]),
    .array([.integer(1), .string("a"), .null, .array([.bool(true)])]),
    .object([:]),
    .object([
      "outer": .object(["inner": .array([.number(0.25), .object(["": .null])])]),
      "z": .integer(26),
      "a": .string("first"),
    ]),
  ]

  static let sdkValues: [Value] = [
    .null,
    .bool(true),
    .bool(false),
    .int(0),
    .int(-1),
    .int(Int.max),
    .int(Int.min),
    .double(1.5),
    .double(2.0),
    .double(-0.0),
    .double(Double.greatestFiniteMagnitude),
    .double(Double.leastNonzeroMagnitude),
    .string(""),
    .string("plain"),
    .string("e\u{301} \u{1F30D} \u{05D0}\u{05D1} \u{0} \"quoted\" \\ /"),
    .array([]),
    .array([.int(1), .string("a"), .null, .array([.bool(true)])]),
    .object([:]),
    .object([
      "outer": .object(["inner": .array([.double(0.25), .object(["": .null])])]),
      "z": .int(26),
      "a": .string("first"),
    ]),
  ]

  /// Doubles that compare equal to something they are not, or to nothing.
  static let awkwardDoubles: [Double] = [
    -0.0,
    0.0,
    2.0,
    .nan,
    .infinity,
    -.infinity,
    .leastNonzeroMagnitude,
    .greatestFiniteMagnitude,
    0.1,
  ]
}
