import Foundation
import RozmovaTestSupport

@main
struct RozmovaLogicTestsMain {
    static func main() {
        let failures = MainActor.assumeIsolated { LogicSuite.runAll() }
        if failures.isEmpty {
            print("LogicSuite: all checks passed")
            return
        }
        print("LogicSuite: \(failures.count) failure(s)")
        for failure in failures {
            print(" ✗ \(failure.name): \(failure.message)")
        }
        exit(1)
    }
}
