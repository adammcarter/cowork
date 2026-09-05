import Testing
@testable import Cowork

@Suite struct ThePackageBuildsTests {
    @Test func `the package has a target to open`() {
        _ = Cowork.self
    }
}
