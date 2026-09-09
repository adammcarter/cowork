import Foundation

public enum LegacyOutputFixture {
  public static func write(_ fixture: LegacyRecordsFixture, offset: Int = 0) throws -> URL {
    let directory = fixture.root.url.appending(path: LegacyRecordsFixture.id)
    let path = directory.appending(path: "record.json")
    var record = try JSONSerialization
      .jsonObject(with: Data(contentsOf: path)) as? [String: Any] ?? [:]
    record["captureState"] = "sealed"
    record["captureDetail"] = "generation"
    try JSONSerialization.data(withJSONObject: record).write(to: path)
    let output = directory.appending(path: "output")
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let header = try JSONSerialization.data(withJSONObject: [
      "version": 3,
      "dispatch": LegacyRecordsFixture.id,
      "generation": "generation",
      "stdout": ["offset": offset, "length": 3],
      "stderr": ["offset": 3, "length": 1],
    ])
    var bytes = Data("cowork-output-1\n\(header.count)\n".utf8)
    bytes.append(header)
    bytes.append(contentsOf: [0, 255, 10, 65])
    let file = output.appending(path: "generation")
    try bytes.write(to: file)
    return file
  }
}
