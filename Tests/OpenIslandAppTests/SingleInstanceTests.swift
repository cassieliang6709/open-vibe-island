import Foundation
import Testing
@testable import OpenIslandApp

struct SingleInstanceTests {
    private typealias RunningApp = SingleInstance.RunningApp
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private var release: SingleInstance.RunningApp {
        RunningApp(pid: 10, bundleID: "app.openisland.OpenIsland", launchedAt: t0)
    }
    private var dev: SingleInstance.RunningApp {
        RunningApp(pid: 20, bundleID: "app.openisland.dev", launchedAt: t0.addingTimeInterval(5))
    }

    private func yields(
        _ current: SingleInstance.RunningApp,
        to others: [SingleInstance.RunningApp],
        environment: [String: String] = [:],
        isHarnessRun: Bool = false
    ) -> pid_t? {
        SingleInstance.appToYieldTo(
            current: current, running: others + [current], environment: environment, isHarnessRun: isHarnessRun
        )?.pid
    }

    @Test func onlyTheNewerCopyYields() {
        #expect(yields(dev, to: [release]) == 10)
        #expect(yields(release, to: [dev]) == nil)
        var twin = dev
        twin.pid = 21
        #expect(yields(twin, to: [dev]) == 20)
        #expect(yields(dev, to: [twin]) == nil)
    }

    @Test func unbundledRunsYieldToo() {
        #expect(yields(RunningApp(pid: 5, bundleID: nil, launchedAt: nil), to: [release]) == 10)
    }

    @Test func runsAloneOrNextToOtherApps() {
        #expect(yields(dev, to: []) == nil)
        let other = RunningApp(pid: 1, bundleID: "com.apple.finder", launchedAt: t0)
        #expect(yields(dev, to: [other]) == nil)
    }

    @Test func environmentAndHarnessRunsAllowASecondCopy() {
        #expect(yields(dev, to: [release], environment: [SingleInstance.allowMultipleEnvironmentKey: "1"]) == nil)
        #expect(yields(dev, to: [release], environment: [SingleInstance.allowMultipleEnvironmentKey: "0"]) == 10)
        #expect(yields(dev, to: [release], isHarnessRun: true) == nil)
    }
}
