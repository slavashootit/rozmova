import XCTest
import RozmovaTestSupport

/// XCTest wrapper around LogicSuite — used by `swift test` on machines with full Xcode.
@MainActor
final class LogicSuiteTests: XCTestCase {
    func testLogicSuite() {
        let failures = LogicSuite.runAll()
        if !failures.isEmpty {
            let detail = failures.map { "\($0.name): \($0.message)" }.joined(separator: "\n")
            XCTFail("LogicSuite failures:\n\(detail)")
        }
    }
}
