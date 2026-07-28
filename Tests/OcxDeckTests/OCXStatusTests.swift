import Foundation
import XCTest
@testable import OcxDeck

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

    func testBuildsLaunchAgentForTheAppBundle() throws {
        let appURL = URL(fileURLWithPath: "/Applications/OcxDeck.app")
        let data = try LaunchAtLoginManager.plistData(appURL: appURL)
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )

        XCTAssertEqual(plist["Label"] as? String, "app.ocxgui.menubar.login-item")
        XCTAssertEqual(
            plist["ProgramArguments"] as? [String],
            ["/usr/bin/open", "-g", "/Applications/OcxDeck.app"]
        )
        XCTAssertEqual(plist["RunAtLoad"] as? Bool, true)
    }

    func testExtractsAndComparesOpenCodexVersions() {
        XCTAssertEqual(OpenCodexVersion.extract(from: "opencodex 2.7.42\n"), "2.7.42")
        XCTAssertEqual(OpenCodexVersion.extract(from: "2.8.0-preview.3\n"), "2.8.0-preview.3")
        XCTAssertTrue(OpenCodexVersion.isNewer("2.7.10", than: "2.7.9"))
        XCTAssertTrue(OpenCodexVersion.isNewer("2.8.0", than: "2.8.0-preview.3"))
        XCTAssertFalse(OpenCodexVersion.isNewer("2.7.42", than: "2.7.42"))
    }
}
