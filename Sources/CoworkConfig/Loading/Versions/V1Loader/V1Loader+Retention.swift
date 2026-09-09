extension V1Loader {
  static func retention(from table: [String: ConfigValue]) -> Retention {
    Retention(
      ttlSeconds: table["ttl_seconds"]?.integer,
      liveBytesPerSource: table["live_bytes_per_source"]?.integer,
      liveBytesTotal: table["live_bytes_total"]?.integer,
      liveMirrorBytesPerSource: table["live_mirror_bytes_per_source"]?.integer,
      liveMirrorBytesTotal: table["live_mirror_bytes_total"]?.integer,
      sealedBytesTotal: table["sealed_bytes_total"]?.integer,
    )
  }
}
