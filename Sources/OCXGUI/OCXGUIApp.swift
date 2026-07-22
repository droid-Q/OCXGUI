import AppKit
import SwiftUI

@main
struct OCXGUIApp: App {
    @StateObject private var monitor = OCXMonitor()

    init() {
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    var body: some Scene {
        MenuBarExtra {
            OCXMenuView(monitor: monitor)
        } label: {
            Label("OCX", systemImage: monitor.menuBarSymbol)
        }
        .menuBarExtraStyle(.window)
    }
}

struct OCXMenuView: View {
    @ObservedObject var monitor: OCXMonitor

    var body: some View {
        VStack(spacing: 0) {
            statusHeader
            Divider()
            actions
            Divider()
            footer
        }
        .frame(width: 360)
    }

    private var statusHeader: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color(nsColor: monitor.stateColor))
                .frame(width: 10, height: 10)
                .shadow(color: Color(nsColor: monitor.stateColor).opacity(0.35), radius: 4)

            VStack(alignment: .leading, spacing: 3) {
                Text(monitor.stateTitle)
                    .font(.headline)
                Text(monitor.stateDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            Button {
                Task { await monitor.refresh() }
            } label: {
                if monitor.isRefreshing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .buttonStyle(.plain)
            .help("立即刷新")
            .disabled(monitor.isRefreshing || monitor.isBusy)
        }
        .padding(16)
    }

    private var actions: some View {
        VStack(spacing: 12) {
            Button(action: monitor.openDashboard) {
                Label("打开 OpenCodex Web GUI", systemImage: "safari")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(monitor.isBusy)

            VStack(alignment: .leading, spacing: 8) {
                Text("自动启动")
                    .font(.subheadline.weight(.semibold))

                AutoStartRow(
                    symbol: "bolt.circle",
                    title: "登录后常驻",
                    detail: "由 launchd 保持代理运行，异常退出后自动重启。",
                    status: monitor.serviceStateText,
                    installed: monitor.status?.serviceInstalled == true,
                    busy: monitor.isBusy,
                    action: monitor.installService
                )

                AutoStartRow(
                    symbol: "terminal",
                    title: "使用时按需启动",
                    detail: "安装 Codex shim，运行 codex 时自动执行 ocx ensure。",
                    status: monitor.shimStateText,
                    installed: monitor.status?.shimInstalled == true,
                    busy: monitor.isBusy,
                    action: monitor.installShim
                )
            }

            if let feedback = monitor.feedback {
                Label(
                    feedback.text,
                    systemImage: feedback.success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundStyle(feedback.success ? Color.green : Color.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
    }

    private var footer: some View {
        HStack {
            if let provider = monitor.status?.defaultProvider {
                Text("默认：\(provider)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("退出") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }
}

private struct AutoStartRow: View {
    let symbol: String
    let title: String
    let detail: String
    let status: String
    let installed: Bool
    let busy: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(installed ? Color.green : Color.accentColor)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.subheadline.weight(.medium))
                    Text(status)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(installed ? Color.green : Color.secondary)
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button(installed ? "重装" : "安装", action: action)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(busy)
        }
        .padding(11)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
    }
}
