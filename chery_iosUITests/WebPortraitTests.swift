import XCTest

final class WebPortraitTests: XCTestCase {
    @MainActor
    func testLocalWebPageStaysPortrait() throws {
        continueAfterFailure = false
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        let app = XCUIApplication()
        app.launch()
        let entry = app.buttons["测试宿主进度回调（bridge_test）"]
        XCTAssertTrue(entry.waitForExistence(timeout: 15))

        device.orientation = .landscapeLeft
        XCTAssertGreaterThan(app.frame.width, app.frame.height, "原生页应能横屏")
        if !entry.isHittable { app.swipeUp() }
        entry.tap()
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 10))
        XCTAssertTrue(web.buttons["扫码"].waitForExistence(timeout: 18))
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait, .landscapeRight] {
            device.orientation = orientation
            let frame = web.frame
            print("QX orientation=\(orientation.rawValue) app=\(app.frame) web=\(frame)")
            XCTAssertLessThan(app.frame.width, app.frame.height)
            XCTAssertLessThan(frame.width, frame.height, "H5 应保持竖屏")
            XCTAssertEqual(frame.width, app.frame.width, accuracy: 1)
            XCTAssertTrue(web.buttons["扫码"].isHittable)
        }
    }

    @MainActor
    func testBridgeBackRestoresLandscape() {
        continueAfterFailure = false
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        device.orientation = .landscapeRight
        let app = XCUIApplication()
        // 本地测试页通过 SDK 的 goBack 主动返回。
        app.launchArguments = ["-qxAutoTestClose"]
        app.launch()
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 10))
        XCTAssertTrue(web.waitForNonExistence(timeout: 15))
        XCTAssertTrue(app.buttons["测试宿主进度回调（bridge_test）"].waitForExistence(timeout: 5))
        // 真机转屏比模拟器慢，等旋转动画结束再判断。
        let landscape = NSPredicate { _, _ in app.frame.width > app.frame.height }
        _ = XCTWaiter.wait(for: [expectation(for: landscape, evaluatedWith: nil)], timeout: 5)
        print("QX after goBack: \(app.frame)")
        XCTAssertGreaterThan(app.frame.width, app.frame.height, "返回原生页面后应恢复横屏")
    }
}
