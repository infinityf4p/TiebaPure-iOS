import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Only the system share sheet materializes the file. Clearing the log
/// invalidates the in-memory snapshot and leaves no app-owned temporary copy.
private struct DiagnosticExport: Transferable {
    let text: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { item in
            Data(item.text.utf8)
        }
        .suggestedFileName("TiebaPure-diagnostics.txt")
    }
}

struct DiagnosticsLogView: View {
    @State private var entries: [AppLog.Entry] = []
    @State private var export: DiagnosticExport?
    @State private var isRecordingEnabled = false
    @State private var requestID = UUID()

    var body: some View {
        List {
            Section {
                LabeledContent("最近记录", value: "\(entries.count) 条")

                if let export {
                    ShareLink(item: export, preview: SharePreview("TiebaPure 诊断日志")) {
                        Label("分享日志", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("diagnostics-export-share")
                } else {
                    Button {
                        Task { await prepareExport() }
                    } label: {
                        Label("准备导出", systemImage: "doc.text")
                    }
                    .disabled(entries.isEmpty)
                    .accessibilityIdentifier("diagnostics-export-button")
                }

                Button(role: .destructive) {
                    requestID = UUID()
                    export = nil
                    entries = []
                    Task { await AppLog.shared.clear() }
                } label: {
                    Label("清空日志", systemImage: "trash")
                }
                .disabled(entries.isEmpty)
                .accessibilityIdentifier("diagnostics-clear-button")
            } header: {
                Text("诊断")
            } footer: {
                Text(
                    isRecordingEnabled
                        ? "日志仅保存在内存中。导出包含设备类型、系统版本、请求计数与耗时。分享前请检查内容。"
                        : "记录已关闭。可在「设置 → 诊断」里重新开启。"
                )
                .accessibilityIdentifier("diagnostics-recording-footer")
            }

            Section("最近记录") {
                if entries.isEmpty {
                    Text(
                        isRecordingEnabled
                            ? "暂无记录。回到首页或进吧刷新一次，再回来查看。"
                            : "记录已关闭，所以这里是空的。"
                    )
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("diagnostics-empty")
                } else {
                    ForEach(entries.reversed()) { entry in
                        VStack(alignment: .leading, spacing: TiebaPureTheme.Spacing.xxs) {
                            HStack(spacing: TiebaPureTheme.Spacing.xs) {
                                Text(entry.level.rawValue)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(levelColor(entry.level))
                                Text(entry.category)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 0)
                            }
                            Text(entry.message)
                                .font(.system(.footnote, design: .monospaced))
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, TiebaPureTheme.Spacing.xxs)
                    }
                }
            }
        }
        .navigationTitle("诊断日志")
        .task { await reload() }
        .refreshable { await reload() }
        .onDisappear {
            requestID = UUID()
            export = nil
        }
    }

    private func levelColor(_ level: AppLog.Level) -> Color {
        switch level {
        case .info: return .secondary
        case .warning: return .orange
        case .error: return .red
        }
    }

    private func reload() async {
        let id = UUID()
        requestID = id
        export = nil
        isRecordingEnabled = AppLog.isEnabled
        let recent = await AppLog.shared.recent(200)
        guard requestID == id, !Task.isCancelled else { return }
        entries = recent
    }

    private func prepareExport() async {
        guard !entries.isEmpty else { return }
        let id = requestID
        let device = UIDevice.current
        let summary = "\(device.systemName) \(device.systemVersion) / \(device.model)"
        let text = await AppLog.shared.exportText(deviceSummary: summary)
        guard id == requestID, !Task.isCancelled, !entries.isEmpty else { return }
        export = DiagnosticExport(text: text)
    }
}
