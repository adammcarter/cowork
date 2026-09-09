struct LegacyOutputManifest: Decodable {
  let version: Int
  let dispatch: String
  let generation: String
  let stdout: LegacyOutputExtent
  let stderr: LegacyOutputExtent
}
