import XCTest
@testable import HomeroomCore

final class SelfTestTests: XCTestCase {
    func testCoreRules() throws {
        _ = try SelfTest.run()
    }
}
