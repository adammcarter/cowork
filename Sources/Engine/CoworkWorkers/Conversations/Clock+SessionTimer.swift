extension Clock where Duration == Swift.Duration {
  func sessionTimer(
    seconds: Int,
    reason: String,
    expire: @escaping @Sendable (String) async -> Void,
  ) -> Task<Void, Never> {
    let deadline = now.advanced(by: .seconds(seconds))
    return Task {
      do { try await sleep(until: deadline, tolerance: nil) } catch { return }
      guard !Task.isCancelled else { return }
      await expire("session.\(reason)_expired")
    }
  }
}
