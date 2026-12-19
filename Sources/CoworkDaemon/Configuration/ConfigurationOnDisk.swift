import CoworkContract

/// THE FILE ON DISK, LOOKED AT CHEAPLY.
///
/// Asked on every answer a session is given, so a look must cost a stat and
/// nothing more while the file stands still. Its bytes are digested only when
/// its stamp moves, and loaded only when they digest to something not yet
/// tried. Never replaces what any session runs under: that is decided when a
/// session attaches and nowhere else.
public actor ConfigurationOnDisk: ConfigurationWatching {
  private let reading: any ConfigurationReading
  /// The stamp the last digest was taken under, and what it digested to.
  private var looked: (stamp: FileStamp, digest: String?)?
  /// Whether each content tried so far loaded, by digest. Bounded: a file
  /// edited past the bound starts again, at worst one load per content.
  private var tried: [String: Bool] = [:]
  /// The look under way. Looks run one after another, so sessions asking
  /// together after an edit share its one digest and its one load.
  private var turn: Task<ConfigurationStanding, Never>?

  public init(reading: any ConfigurationReading) {
    self.reading = reading
  }

  // @use-case:daemon.configuration.an-attached-session-is-told-its-file-has-changed#cheap-look
  public func standing(against fingerprint: String?) async -> ConfigurationStanding {
    let previous = turn
    let look = Task {
      _ = await previous?.value
      return await self.look(against: fingerprint)
    }
    turn = look
    return await look.value
  }

  private func look(against fingerprint: String?) async -> ConfigurationStanding {
    guard let fingerprint, let digest = await digest() else { return .unknown }
    guard digest != fingerprint else { return .current }
    return await loads(digest) ? .stale : .unloadable
  }

  /// The file's digest, taken afresh only when its stamp has moved.
  private func digest() async -> String? {
    let stamp = await reading.stamp()
    if let stamp, let looked, looked.stamp == stamp {
      return looked.digest
    }
    let digest = await reading.digest()
    looked = stamp.map { ($0, digest) }
    return digest
  }

  /// Whether bytes that digest to `digest` load, tried once per content.
  private func loads(_ digest: String) async -> Bool {
    if let loads = tried[digest] {
      return loads
    }
    let loads: Bool
    do {
      _ = try await reading.read()
      loads = true
    } catch {
      loads = false
    }
    if tried.count >= 16 {
      tried.removeAll()
    }
    tried[digest] = loads
    return loads
  }
  // @use-case:end daemon.configuration.an-attached-session-is-told-its-file-has-changed#cheap-look
}
