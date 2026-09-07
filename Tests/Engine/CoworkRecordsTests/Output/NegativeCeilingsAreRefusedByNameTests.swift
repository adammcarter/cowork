//: @use-case:records.output.negative_ceilings_are_refused_by_name
import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("records.output.negative_ceilings_are_refused_by_name")
struct NegativeCeilingsAreRefusedByNameTests {
  @Test(arguments: ["liveBytesPerSource", "liveBytesTotal", "sealedBytesTotal"], [-1, Int.min])
  func `negative ceiling construction is refused with its name`(name: String, value: Int) {
    #expect(throws: OutputCeilingFailure.negative(name: name, value: value)) {
      switch name {
      case "liveBytesPerSource": _ = try OutputCeilings(liveBytesPerSource: value)
      case "liveBytesTotal": _ = try OutputCeilings(liveBytesTotal: value)
      default: _ = try OutputCeilings(sealedBytesTotal: value)
      }
    }
  }
}

//: @use-case:end records.output.negative_ceilings_are_refused_by_name
