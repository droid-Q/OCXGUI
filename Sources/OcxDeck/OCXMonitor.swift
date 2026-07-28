import AppKit
import Darwin
import Foundation

struct OCXStatus: Decodable, Equatable {
    struct Proxy: Decodable, Equatable {
        struct Health: Decodable, Equatable {
            let ok: Bool
            let url: String
            let message: String
        }

        let running: Bool
        let pid: Int?
        let health: Health
    }

    struct Dashboard: Decodable, Equatable {
        let url: String
    }

    struct Summary: Decodable, Equatable {
        let summary: String
    }

    let proxy: Proxy
    let dashboard: Dashboard
    let defaultProvider: String?
    let service: Summary
    let codexShim: Summary

    var dashboardURL: URL? { URL(string: dashboard.url) }

    var serviceInstalled: Bool {
        let value = service.summary.lowercased()
        return value.contains("installed") && !value.contains("not installed")
    }

    var shimInstalled: Bool {
        let value = codexShim.summary.lowercased()
        return !value.contains("not installed")
            && (value.contains("shim present") || value.contains("installed"))
    }

    static func decode(commandOutput: String) throws -> OCXStatus {
        let decoder = JSONDecoder()
        if let direct = try? decoder.decode(Self.self, from: Data(commandOutput.utf8)) {
            return direct
        }

        guard let start = commandOutput.firstIndex(of: "{"),
              let end = commandOutput.lastIndex(of: "}") else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: [], debugDescription: "ocx status did not return JSON")
            )
        }
        return try decoder.decode(Self.self, from: Data(commandOutput[start...end].utf8))
    }
}

struct OCXCommandResult {
    let exitCode: Int32
    let standardOutput: String
    let standardError: String
    let timedOut: Bool

    var succeeded: Bool { exitCode == 0 && !timedOut }

    var failureMessage: String {
        if timedOut { return "命令执行超时，请稍后重试。" }
        if exitCode == 127 { return "未找到 ocx。请先安装 OpenCodex，并确认终端中可执行 ocx。" }
        let detail = standardError.trimmingCharacters(in: .whitespacesAndNewlines)
        if !detail.isEmpty { return detail }
        let output = standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        return output.isEmpty ? "ocx 命令执行失败（退出码 \(exitCode)）。" : output
    }
}

enum OCXCLI {
    static func run(_ arguments: [String], timeout: TimeInterval = 15) async -> OCXCommandResult {
        await run(command: "ocx", arguments: arguments, timeout: timeout)
    }

    static func latestVersion(tag: String) async -> OCXCommandResult {
        await run(
            command: "npm",
            arguments: ["view", "@bitkyc08/opencodex@\(tag)", "version"],
            timeout: 20
        )
    }

    private static func run(
        command: String,
        arguments: [String],
        timeout: TimeInterval
    ) async -> OCXCommandResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(
                    returning: runSynchronously(command, arguments: arguments, timeout: timeout)
                )
            }
        }
    }

    private static func runSynchronously(
        _ command: String,
        arguments: [String],
        timeout: TimeInterval
    ) -> OCXCommandResult {
        let process = Process()
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        let timeoutLock = NSLock()
        var timedOut = false

        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lic", #"exec "$0" "$@""#, command] + arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        do {
            try process.run()
        } catch {
            return OCXCommandResult(
                exitCode: -1,
                standardOutput: "",
                standardError: error.localizedDescription,
                timedOut: false
            )
        }

        let timeoutWork = DispatchWorkItem {
            timeoutLock.lock()
            defer { timeoutLock.unlock() }
            guard process.isRunning else { return }
            timedOut = true
            process.terminate()
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: timeoutWork)

        process.waitUntilExit()
        timeoutWork.cancel()

        let output = String(
            data: outputPipe.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8
        ) ?? ""
        let error = String(
            data: errorPipe.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8
        ) ?? ""

        timeoutLock.lock()
        let didTimeOut = timedOut
        timeoutLock.unlock()

        return OCXCommandResult(
            exitCode: process.terminationStatus,
            standardOutput: output,
            standardError: error,
            timedOut: didTimeOut
        )
    }
}

enum OpenCodexVersion {
    static func extract(from output: String) -> String? {
        for rawToken in output.split(whereSeparator: { $0.isWhitespace }) {
            let token = rawToken.trimmingCharacters(in: CharacterSet(charactersIn: "vV,;"))
            let core = token.split(separator: "-", maxSplits: 1)[0]
            let numbers = core.split(separator: ".")
            if numbers.count >= 2, numbers.allSatisfy({ Int($0) != nil }) {
                return token
            }
        }
        return nil
    }

    static func isNewer(_ latest: String, than current: String) -> Bool {
        let latestParts = normalized(latest).split(separator: "-", maxSplits: 1).map(String.init)
        let currentParts = normalized(current).split(separator: "-", maxSplits: 1).map(String.init)
        let coreOrder = latestParts[0].compare(currentParts[0], options: .numeric)
        if coreOrder != .orderedSame { return coreOrder == .orderedDescending }

        let latestPrerelease = latestParts.count > 1 ? latestParts[1] : nil
        let currentPrerelease = currentParts.count > 1 ? currentParts[1] : nil
        switch (latestPrerelease, currentPrerelease) {
        case (nil, nil), (.some, nil): return false
        case (nil, .some): return true
        case let (.some(latest), .some(current)):
            return latest.compare(current, options: .numeric) == .orderedDescending
        }
    }

    private static func normalized(_ version: String) -> String {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.first == "v" || trimmed.first == "V" ? String(trimmed.dropFirst()) : trimmed
    }
}

enum LaunchAtLoginState: Equatable {
    case off
    case on
    case unavailable

    var isOn: Bool { self == .on }
    var canChange: Bool { self != .unavailable }

    var displayText: String {
        switch self {
        case .off: "已关闭"
        case .on: "已开启"
        case .unavailable: "请从 OcxDeck.app 运行"
        }
    }
}

enum LaunchAtLoginManager {
    private static let label = "app.ocxgui.menubar.login-item"

    private enum Error: LocalizedError {
        case appBundleRequired
        case launchctl(String)

        var errorDescription: String? {
            switch self {
            case .appBundleRequired:
                "请先从 OcxDeck.app 启动应用。"
            case .launchctl(let message):
                "launchctl 执行失败：\(message)"
            }
        }
    }

    private static var appURL: URL { Bundle.main.bundleURL.standardizedFileURL }
    private static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }
    private static var serviceTarget: String { "gui/\(getuid())/\(label)" }

    static var state: LaunchAtLoginState {
        guard appURL.pathExtension.lowercased() == "app" else { return .unavailable }
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dictionary = plist as? [String: Any],
              let arguments = dictionary["ProgramArguments"] as? [String],
              arguments.last == appURL.path else { return .off }
        return .on
    }

    static func setEnabled(_ enabled: Bool) throws {
        guard appURL.pathExtension.lowercased() == "app" else { throw Error.appBundleRequired }
        if enabled {
            try runLaunchctl(["bootout", serviceTarget], ignoringFailure: true)
            let directory = plistURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try plistData(appURL: appURL).write(to: plistURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: plistURL.path)
            do {
                try runLaunchctl(["bootstrap", "gui/\(getuid())", plistURL.path])
            } catch {
                try? FileManager.default.removeItem(at: plistURL)
                throw error
            }
        } else {
            try runLaunchctl(["bootout", serviceTarget], ignoringFailure: true)
            if FileManager.default.fileExists(atPath: plistURL.path) {
                try FileManager.default.removeItem(at: plistURL)
            }
        }
    }

    static func plistData(appURL: URL) throws -> Data {
        try PropertyListSerialization.data(
            fromPropertyList: [
                "Label": label,
                "ProgramArguments": ["/usr/bin/open", "-g", appURL.standardizedFileURL.path],
                "RunAtLoad": true,
                "LimitLoadToSessionType": "Aqua"
            ],
            format: .xml,
            options: 0
        )
    }

    private static func runLaunchctl(_ arguments: [String], ignoringFailure: Bool = false) throws {
        let process = Process()
        let errorPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errorPipe
        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 || ignoringFailure else {
            let message = String(
                data: errorPipe.fileHandleForReading.readDataToEndOfFile(),
                encoding: .utf8
            )?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw Error.launchctl(message?.isEmpty == false ? message! : "退出码 \(process.terminationStatus)")
        }
    }
}

@MainActor
final class OCXMonitor: ObservableObject {
    enum ProxyState: Equatable {
        case checking
        case running
        case stopped
        case unhealthy
        case unavailable
    }

    struct Feedback: Equatable {
        let success: Bool
        let text: String
    }

    @Published private(set) var status: OCXStatus?
    @Published private(set) var state: ProxyState = .checking
    @Published private(set) var isRefreshing = false
    @Published private(set) var isBusy = false
    @Published private(set) var isChangingLaunchAtLogin = false
    @Published private(set) var feedback: Feedback?
    @Published private(set) var launchAtLoginState = LaunchAtLoginManager.state
    @Published private(set) var currentVersion: String?
    @Published private(set) var latestVersion: String?
    @Published private(set) var isCheckingVersion = false
    @Published private(set) var isUpdatingOpenCodex = false
    @Published private(set) var versionCheckError: String?

    private var timer: Timer?

    init() {
        Task { await refresh() }
        timer = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refresh()
            }
        }
    }

    deinit {
        timer?.invalidate()
    }

    var menuBarSymbol: String {
        switch state {
        case .checking: "arrow.triangle.2.circlepath"
        case .running: "bolt.horizontal.fill"
        case .stopped: "bolt.horizontal"
        case .unhealthy: "exclamationmark.triangle.fill"
        case .unavailable: "questionmark.circle"
        }
    }

    var stateTitle: String {
        switch state {
        case .checking: "正在检测代理"
        case .running: "代理运行中"
        case .stopped: "代理未运行"
        case .unhealthy: "代理状态异常"
        case .unavailable: "OpenCodex 不可用"
        }
    }

    var stateDetail: String {
        switch state {
        case .checking:
            "正在读取 ocx 状态"
        case .running:
            status?.proxy.pid.map { "PID \($0) · \(status?.dashboard.url ?? "")" }
                ?? (status?.dashboard.url ?? "服务可访问")
        case .stopped:
            status?.dashboard.url ?? "点击下方按钮可启动并打开 Web GUI"
        case .unhealthy:
            status?.proxy.health.message ?? "PID 存在，但健康检查失败"
        case .unavailable:
            feedback?.text ?? "请先安装 OpenCodex"
        }
    }

    var stateColor: NSColor {
        switch state {
        case .checking: .systemOrange
        case .running: .systemGreen
        case .stopped: .secondaryLabelColor
        case .unhealthy, .unavailable: .systemRed
        }
    }

    var serviceStateText: String {
        guard let summary = status?.service.summary.lowercased() else { return "等待检测" }
        if summary.contains("not installed") { return "未安装" }
        if summary.contains("stale") { return "需要修复" }
        if summary.contains("not loaded") { return "已安装 · 未加载" }
        return "已安装"
    }

    var shimStateText: String {
        guard let status else { return "等待检测" }
        return status.shimInstalled ? "已安装" : "未安装"
    }

    var updateAvailable: Bool {
        guard let currentVersion, let latestVersion else { return false }
        return OpenCodexVersion.isNewer(latestVersion, than: currentVersion)
    }

    var versionStateText: String {
        if let currentVersion {
            if updateAvailable, let latestVersion {
                return "v\(currentVersion) · 有新版本 v\(latestVersion)"
            }
            if versionCheckError != nil { return "v\(currentVersion) · 查询失败" }
            if latestVersion != nil { return "v\(currentVersion) · 已是最新版" }
            return "v\(currentVersion)"
        }
        if isCheckingVersion { return "正在查询版本…" }
        return versionCheckError ?? "打开菜单时查询"
    }

    func refresh(preservingFeedback: Bool = false) async {
        guard !isRefreshing, !isBusy else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        launchAtLoginState = LaunchAtLoginManager.state

        let result = await OCXCLI.run(["status", "--json"], timeout: 8)
        guard result.succeeded else {
            state = .unavailable
            feedback = Feedback(success: false, text: result.failureMessage)
            return
        }

        do {
            let decoded = try OCXStatus.decode(commandOutput: result.standardOutput)
            status = decoded
            if !preservingFeedback {
                feedback = nil
            }
            if decoded.proxy.health.ok {
                state = .running
            } else if decoded.proxy.pid != nil {
                state = .unhealthy
            } else {
                state = .stopped
            }
        } catch {
            state = .unavailable
            feedback = Feedback(success: false, text: "无法解析 ocx 状态：\(error.localizedDescription)")
        }
    }

    func openDashboard() {
        if status?.proxy.health.ok == true, let url = status?.dashboardURL {
            let opened = NSWorkspace.shared.open(url)
            feedback = Feedback(
                success: opened,
                text: opened ? "已在默认浏览器打开 Web GUI。" : "无法打开默认浏览器。"
            )
            return
        }
        perform(["gui"], successMessage: "已启动代理并打开 Web GUI。", timeout: 30)
    }

    func installService() {
        perform(["service", "install"], successMessage: "launchd 常驻服务已安装并启动。", timeout: 45)
    }

    func installShim() {
        perform(["codex-shim", "install"], successMessage: "Codex 按需启动已安装。", timeout: 45)
    }

    func checkVersion() async {
        guard !isCheckingVersion, !isUpdatingOpenCodex else { return }
        isCheckingVersion = true
        versionCheckError = nil
        defer { isCheckingVersion = false }

        let currentResult = await OCXCLI.run(["--version"], timeout: 8)
        guard currentResult.succeeded,
              let current = OpenCodexVersion.extract(from: currentResult.standardOutput) else {
            versionCheckError = currentResult.failureMessage
            return
        }
        currentVersion = current

        let tag = current.contains("-preview.") ? "preview" : "latest"
        let latestResult = await OCXCLI.latestVersion(tag: tag)
        guard latestResult.succeeded,
              let latest = OpenCodexVersion.extract(from: latestResult.standardOutput) else {
            versionCheckError = latestResult.failureMessage
            return
        }
        latestVersion = latest
    }

    func updateOpenCodex() {
        guard updateAvailable, !isBusy, !isUpdatingOpenCodex else { return }
        Task {
            isBusy = true
            isUpdatingOpenCodex = true
            feedback = nil
            let result = await OCXCLI.run(["update"], timeout: 300)
            isBusy = false
            isUpdatingOpenCodex = false

            guard result.succeeded else {
                feedback = Feedback(success: false, text: result.failureMessage)
                return
            }
            feedback = Feedback(success: true, text: "OpenCodex 升级完成。")
            await checkVersion()
            await refresh(preservingFeedback: true)
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard !isChangingLaunchAtLogin else { return }
        isChangingLaunchAtLogin = true
        feedback = nil
        defer { isChangingLaunchAtLogin = false }

        do {
            try LaunchAtLoginManager.setEnabled(enabled)
            launchAtLoginState = LaunchAtLoginManager.state
            feedback = Feedback(
                success: true,
                text: enabled ? "OcxDeck 已开启登录时自动启动。" : "OcxDeck 已取消登录时自动启动。"
            )
        } catch {
            launchAtLoginState = LaunchAtLoginManager.state
            feedback = Feedback(success: false, text: "修改登录启动失败：\(error.localizedDescription)")
        }
    }

    private func perform(_ arguments: [String], successMessage: String, timeout: TimeInterval) {
        guard !isBusy else { return }
        Task {
            isBusy = true
            feedback = nil
            let result = await OCXCLI.run(arguments, timeout: timeout)
            isBusy = false
            feedback = Feedback(
                success: result.succeeded,
                text: result.succeeded ? successMessage : result.failureMessage
            )
            await refresh(preservingFeedback: true)
        }
    }
}
