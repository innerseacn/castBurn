// castburn — SwiftUI GUI（v0 脚手架：盘状态展示 + 拖入文件 + 进度）
//
// 设计（spec: docs/specs/castburn-v1.md）：
//  - 单一动词：拷贝文件（拖入或选择）
//  - 主视图 = 盘状态五态 + 拷贝操作 + 进度
//  - 明确提示：只能追加，不能删除
//  - v0 用 Timer 轮询引擎（2s 盘状态 / 0.5s 刻录进度），后续可换通知驱动

import SwiftUI
import AppKit
import CastBurnEngine

// MARK: - 应用状态

final class AppModel: ObservableObject {
    @Published var devices: [DeviceInfo] = []
    @Published var selectedBsd: String?
    @Published var discStatus: DiscStatus = DiscStatus(kind: .noDrive)
    @Published var pendingFiles: [URL] = []
    @Published var burn: BurnOperation?
    @Published var burnProgress: BurnOperation.Progress?
    @Published var lastError: String?

    private var pollTimer: Timer?

    init() {
        refreshDevices()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    var selectedDevice: DeviceInfo? {
        if let bsd = selectedBsd {
            return devices.first { $0.bsdName == bsd }
        }
        return devices.first
    }

    func tick() {
        refreshDevices()
        if let op = burn, !op.isFinished {
            op.poll()
            burnProgress = op.progress
            if op.isFinished {
                if case .failed(let err) = op.progress.state {
                    let extra = op.statusSummary()
                    lastError = "刻录失败：\(err)" + (extra.isEmpty ? "" : "\n── 原始状态 ──\n" + extra)
                } else {
                    lastError = nil
                }
                burn = nil
                refreshDevices()
            }
        }
    }

    private func refreshDevices() {
        devices = DiscProbe.devices()
        if let sel = selectedDevice {
            selectedBsd = sel.bsdName
            discStatus = sel.status
        } else if let first = devices.first {
            selectedBsd = first.bsdName
            discStatus = first.status
        } else {
            discStatus = DiscStatus(kind: .noDrive)
        }
    }

    var canBurn: Bool {
        guard let op = burn else { return false }
        return !op.isFinished
    }

    func addFiles(_ urls: [URL]) {
        for u in urls where !pendingFiles.contains(u) {
            pendingFiles.append(u)
        }
    }

    func startBurn() {
        guard let info = selectedDevice else { return }
        guard info.status.kind == .blank || info.status.kind == .appendable else {
            lastError = "当前盘状态不可写：\(discStatus)"
            return
        }
        guard let device = DiscProbe.device(bsdName: info.bsdName) else {
            lastError = "设备已消失"
            return
        }
        do {
            let op = try Burner.start(device: device, files: pendingFiles, options: BurnOptions())
            burn = op
            burnProgress = op.progress
            pendingFiles = []
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }
}

// MARK: - 界面

struct ContentView: View {
    @StateObject private var model = AppModel()

    var body: some View {
        VStack(spacing: 16) {
            if model.devices.count > 1 {
                Picker("设备", selection: Binding(
                    get: { model.selectedBsd ?? "" },
                    set: { model.selectedBsd = $0.isEmpty ? nil : $0 }
                )) {
                    ForEach(model.devices, id: \.bsdName) { d in
                        Text(d.displayName).tag(d.bsdName ?? "")
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }

            StatusCard(status: model.discStatus)

            DropZone(
                files: model.pendingFiles,
                isDisabled: model.canBurn,
                onDrop: { model.addFiles($0); return true },
                onPick: { model.addFiles($0); return true },
                onClear: { model.pendingFiles = [] },
                startAction: { model.startBurn() }
            )

            if model.canBurn, let p = model.burnProgress {
                ProgressView(value: min(max(p.percent, 0), 100) / 100) {
                    Text(progressText(p))
                }
                .progressViewStyle(.linear)
                .controlSize(.regular)
            }

            if let err = model.lastError {
                Text(err)
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            Spacer()

            Text("只能追加文件到盘中，不能删除已刻文件 · 引擎 CDBOW · v0.1")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(minWidth: 460, minHeight: 360)
    }

    private func progressText(_ p: BurnOperation.Progress) -> String {
        switch p.state {
        case .idle: return "等待中"
        case .preparing: return "准备中…"
        case .burning: return "刻录中… \(Int(max(p.percent, 0)))%"
        case .verifying: return "校验中… \(Int(max(p.percent, 0)))%"
        case .done: return "完成"
        case .failed(let e): return "失败：\(e)"
        }
    }
}

struct StatusCard: View {
    let status: DiscStatus

    var body: some View {
        VStack(spacing: 6) {
            Text(statusTitle)
                .font(.title2.weight(.medium))
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(tint.opacity(0.12))
        )
    }


    private var statusTitle: String {
        switch status.kind {
        case .noDrive: return "未检测到光驱"
        case .noMedia: return "光驱中无盘"
        case .blank: return "空白盘，可以写入"
        case .appendable: return "可以追刻"
        case .sealed: return "盘已关闭"
        case .audio: return "音频盘"
        case .unsupported: return "不支持的介质"
        }
    }

    private var detail: String {
        if status.kind == .appendable, let bytes = status.freeBytes {
            return "\(status.mediaType ?? "数据盘") · 已刻 \(status.sessionCount) session · 剩余 \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
        }
        return status.description
    }

    private var tint: Color {
        switch status.kind {
        case .blank, .appendable: return .green
        case .sealed: return .orange
        default: return .gray
        }
    }
}

struct DropZone: View {
    let files: [URL]
    let isDisabled: Bool
    let onDrop: ([URL]) -> Bool
    let onPick: ([URL]) -> Bool
    let onClear: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            if files.isEmpty {
                Text("拖入文件 / 文件夹到这里")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(files, id: \.path) { u in
                    HStack {
                        Image(systemName: u.hasDirectoryPath ? "folder" : "doc")
                        Text(u.lastPathComponent).lineLimit(1)
                        Spacer()
                    }
                    .font(.callout)
                }
                Button("清空列表", action: onClear)
                    .font(.callout)
                    .disabled(isDisabled)
            }

            HStack {
                Button("选择文件…") {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = true
                    panel.canChooseDirectories = true
                    panel.allowsMultipleSelection = true
                    if panel.runModal() == .OK {
                        onPick(panel.urls)
                    }
                }
                .disabled(isDisabled)

                Spacer()

                Button("拷贝到光盘") {
                    // 由外层视图处理（见下方 .onReceive 简化：直接回调）
                    startAction?()
                }
                .buttonStyle(.borderedProminent)
                .disabled(isDisabled || files.isEmpty)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6]))
                .foregroundStyle(.quaternary)
        )
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            // 等所有 provider 加载完再回调（旧实现固定等 0.1s，慢盘上会丢文件）
            let group = DispatchGroup()
            let lock = NSLock()
            var urls = [URL]()
            for p in providers {
                group.enter()
                p.loadItem(forTypeIdentifier: "public.file-url", options: nil) { item, _ in
                    if let url = item as? URL {
                        lock.lock()
                        urls.append(url)
                        lock.unlock()
                    }
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                _ = onDrop(urls)
            }
            return true
        }
    }

    var startAction: (() -> Void)?
}

@main
struct CastBurnApp: App {
    var body: some Scene {
        WindowGroup("castBurn") {
            ContentView()
        }
    }
}
