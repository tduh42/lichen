import XCTest

/// The base of the UI tests that launch the app (`LichenUITest`, `AccessibilityAuditTests`): a
/// test run again after it failed (CI's `-retry-tests-on-failure`) first waits until the runner
/// answers on time again.
///
/// GitHub's macOS runners stall for 1 to 4 minutes now and then (2026-11-30: the per-minute `top`
/// sample missing for up to 236 s, kernel_task busy). Four of five random failures that day fell
/// in a stall, and a retry that started inside the same stall failed in its first seconds
/// ("Failed to terminate com.tduhamel.lichen", DM-10's and RL-10's). The wait: 0.5 s sleeps until
/// 30 s in a row of them woke on time (0.25 s late at most), 4 minutes at most. On a runner that
/// does not stall it costs 30 s, once per retry; a first run never waits.
class RunnerTestCase: XCTestCase {
    /// The tests that failed once in this run.
    private static var failed: Set<String> = []

    override func setUp() {
        super.setUp()
        if RunnerTestCase.failed.contains(name) { waitForTheRunner() }
    }

    override func record(_ issue: XCTIssue) {
        RunnerTestCase.failed.insert(name)
        super.record(issue)
    }

    private func waitForTheRunner() {
        let started = Date()
        var onTime = 0, worst: TimeInterval = 0
        while onTime < 60 && Date().timeIntervalSince(started) < 240 {
            let before = Date()
            Thread.sleep(forTimeInterval: 0.5)
            let late = Date().timeIntervalSince(before) - 0.5
            worst = max(worst, late)
            onTime = late <= 0.25 ? onTime + 1 : 0
        }
        print("Retry of \(name): waited \(Int(Date().timeIntervalSince(started))) s for the runner to answer on time "
              + "(latest wake-up \(String(format: "%.1f", worst)) s late)")
    }
}
