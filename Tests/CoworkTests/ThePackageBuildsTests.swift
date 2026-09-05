import Testing
@testable import Cowork

struct ThePackageBuildsTests {
    @Test func `the package has a target to open`() {
        _ = Cowork.self
    }
}
