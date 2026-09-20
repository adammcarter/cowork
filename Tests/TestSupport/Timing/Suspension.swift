/// A test-controlled suspension; no scheduler delay stands in for an interleaving.
public actor Suspension {
  public private(set) var entered = false
  private var opened = false
  private var waiting: [CheckedContinuation<Void, Never>] = []

  public init(open: Bool = false) {
    opened = open
  }

  public func wait() async {
    entered = true
    guard !opened else { return }
    await withCheckedContinuation { waiting.append($0) }
  }

  public func release() {
    opened = true
    let pending = waiting
    waiting = []
    for waiter in pending {
      waiter.resume()
    }
  }
}
