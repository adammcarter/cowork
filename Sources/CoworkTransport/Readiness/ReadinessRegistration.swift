/// One kernel registration. Its descriptor number is reusable; its identity
/// and unique registration token keep those lifetimes separate.
struct ReadinessRegistration {
  let descriptor: Int32
  let filter: Int16
  private let identity: SocketIdentity

  init(descriptor: Int32, filter: Int16) {
    self.descriptor = descriptor
    self.filter = filter
    identity = SocketIdentity(of: descriptor)
  }

  var isCurrent: Bool {
    identity.still(describes: descriptor)
  }

  func matches(_ descriptor: Int32, _ filter: Int16) -> Bool {
    self.descriptor == descriptor && self.filter == filter && isCurrent
  }
}
