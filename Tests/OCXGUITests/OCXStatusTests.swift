import XCTest
@testable import OCXGUI

final class OCXStatusTests: XCTestCase {
    func testDecodesStatusAfterShellNoiseAndRecognizesBothAutostartModes() throws {
        let output = """
        shell startup message
        {
          "proxy": {
            "running": true,
            "pid": 1234,
            "health": { "ok": true, "url": "http://127.0.0.1:10100/healthz", "message": "ok" }
          },
          "dashboard": { "url": "http://localhost:10100/" },
          "defaultProvider": "anthropic",
          "service": { "summary": "installed, loaded" },
          "codexShim": { "summary": "Codex autostart shim: wrapper shim present." }
        }
        """

        let status = try OCXStatus.decode(commandOutput: output)

        XCTAssertTrue(status.proxy.health.ok)
        XCTAssertEqual(status.proxy.pid, 1234)
        XCTAssertEqual(status.dashboardURL?.absoluteString, "http://localhost:10100/")
        XCTAssertTrue(status.serviceInstalled)
        XCTAssertTrue(status.shimInstalled)
    }
}
