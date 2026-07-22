import AppKit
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
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: runSynchronously(arguments, timeout: timeout))
            }
        }
    }

    private static func runSynchronously(_ arguments: [String], timeout: TimeInterval) -> OCXCommandResult {
        let process = Process()
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        let timeoutLock = NSLock()
        var timedOut = false

        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lic", #"exec ocx "$@""#, "--"] + arguments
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
    @Published private(set) var feedback: Feedback?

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

    func refresh(preservingFeedback: Bool = false) async {
        guard !isRefreshing, !isBusy else { return }
        isRefreshing = true
        defer { isRefreshing = false }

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
