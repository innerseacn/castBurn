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

/// GUI 错误文案的唯一收敛点（票 #09）：引擎抛错 → 展示文本。
func guiErrorText(_ error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? "\(error)"
}

// MARK: - 应用状态

final class AppModel: ObservableObject {
    @Published var devices: [DeviceInfo] = []
    @Published var selectedBsd: String?
    @Published var discStatus: DiscStatus = DiscStatus(kind: .noDrive)
    @Published var pendingFiles: [URL] = []
    /// 待刻录列表里展开的目录（票 #06：目录内部只读展示，删除只作用于顶层）。
    @Published var expandedPendingDirs: Set<String> = []
    @Published var burn: (any BurnRunning)?
    @Published var burnProgress: BurnOperation.Progress?
    @Published var lastError: String?
    @Published var success: String?
    /// 本次实际使用的引擎（展示在底部），nil = 还没烧过
    @Published var activeEngine: String?
    @Published var engineChoice: EngineChoice = .auto
    /// 是否显示读盘浏览器（本环境 CLT 缺 SwiftUIMacros 插件，@State 编译不过，状态统一放 ObservableObject）
    @Published var showBrowser = false
    /// 弹出中（防重复点击）
    @Published var ejecting = false

    private var pollTimer: Timer?

    init() {
        refreshDevices()
        // 开发钩子：直接进读盘浏览器（配合 CASTBURN_INDEV 做无输入 UI 验证/截图）
        if ProcessInfo.processInfo.environment["CASTBURN_OPEN_BROWSER"] != nil {
            showBrowser = true
        }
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
                    success = nil
                } else {
                    lastError = nil
                    success = "刻录完成"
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

    /// 移除一个顶层条目（票 #06）。目录内部文件仅供查看，仍随目录整体写入；
    /// 这里只改 `pendingFiles`，刻录输入语义不变。
    func removeFile(_ url: URL) {
        pendingFiles.removeAll { $0 == url }
        expandedPendingDirs.remove(url.path)
    }

    /// 弹出光盘（票 #02 变体 C）：有挂载自动先解挂，不二次确认。
    func ejectDisc() {
        guard let bsd = selectedBsd, !canBurn, !ejecting,
              discStatus.kind != .noDrive, discStatus.kind != .noMedia else { return }
        ejecting = true
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let outcome = try DiscReader.eject(bsdName: bsd)
                DispatchQueue.main.async {
                    self.ejecting = false
                    self.lastError = nil
                    self.success = outcome == .unmountedAndEjected ? "光盘已解挂并弹出" : "光盘已弹出"
                }
            } catch {
                DispatchQueue.main.async {
                    self.ejecting = false
                    self.lastError = guiErrorText(error)
                }
            }
        }
    }

    func startBurn() {
        guard let info = selectedDevice else { return }
        guard info.status.kind == .blank || info.status.kind == .appendable else {
            lastError = "当前盘状态不可写：\(discStatus)"
            return
        }
        // 引擎选择：自动模式下，可追刻的盘 / 空白 DVD 走路线 B——
        // 框架（CDBOW）对 DVD 写完就封盘，一旦封了后面就再也追刻不了。
        let useRouteB: Bool
        switch engineChoice {
        case .cdbow:
            useRouteB = false
        case .routeB:
            useRouteB = true
        case .auto:
            useRouteB = RouteB.shouldAutoUse(kind: info.status.kind,
                                             mediaType: info.status.mediaType,
                                             toolsAvailable: RouteB.toolsAvailable)
        }
        do {
            if useRouteB {
                let op = try RouteB.start(files: pendingFiles,
                                          bsdName: info.bsdName,
                                          displayName: info.displayName,
                                          status: info.status)
                burn = op
                activeEngine = "cdrecord"
            } else {
                guard let device = DiscProbe.device(bsdName: info.bsdName) else {
                    throw EngineError.deviceGone
                }
                let op = try Burner.start(device: device, files: pendingFiles, options: BurnOptions())
                burn = op
                activeEngine = "CDBOW"
            }
            burnProgress = burn?.progress
            pendingFiles = []
            lastError = nil
            success = nil
        } catch {
            lastError = error.localizedDescription
        }
    }
}

/// 烧录引擎选项。
enum EngineChoice: String, CaseIterable, Identifiable {
    case auto = "自动"
    case cdbow = "CDBOW（框架）"
    case routeB = "cdrecord（路线 B）"
    var id: String { rawValue }
}

// MARK: - 界面

struct ContentView: View {
    @StateObject private var model = AppModel()

    /// 有 session 的盘（可追刻 / 已关闭）才值得浏览。
    /// 开发钩子：CASTBURN_INDEV（见 DiscReader.resolveTarget）设置时也放行，方便对着 fixture 调 UI。
    private var canBrowse: Bool {
        model.discStatus.kind == .appendable || model.discStatus.kind == .sealed
            || ProcessInfo.processInfo.environment["CASTBURN_INDEV"] != nil
    }

    /// 弹出按钮与 AppModel.ejectDisc 共用的门控：盘在位且设备地址可用。
    private var hasEjectableDisc: Bool {
        model.selectedBsd != nil
            && model.discStatus.kind != .noDrive
            && model.discStatus.kind != .noMedia
    }

    var body: some View {
        // 开发钩子：待刻录列表视觉原型（票 #11）
        if ProcessInfo.processInfo.environment["CASTBURN_PENDING_PROTOTYPE"] != nil {
            PendingListPrototypeView(initial: ProcessInfo.processInfo.environment["CASTBURN_PENDING_VARIANT"])
        } else if model.showBrowser {
            DiscBrowserView(bsdName: model.selectedBsd) {
                model.showBrowser = false
            }
        } else {
            burnView
        }
    }

    private var burnView: some View {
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

            Picker("引擎", selection: $model.engineChoice) {
                ForEach(EngineChoice.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu)
            .disabled(model.burn != nil)

            StatusCard(status: model.discStatus)

            // 浏览按 canBrowse 独立门控（CASTBURN_INDEV 无盘也可用）；弹出只按盘在位 + bsd 可用。
            HStack {
                Spacer()
                if canBrowse {
                    Button("浏览光盘内容…") { model.showBrowser = true }
                        .disabled(model.canBurn)
                }
                if hasEjectableDisc {
                    Button("弹出光盘") { model.ejectDisc() }
                        .disabled(model.canBurn || model.ejecting)
                }
            }

            DropZone(
                files: model.pendingFiles,
                expandedDirs: $model.expandedPendingDirs,
                isDisabled: model.canBurn,
                onDrop: { model.addFiles($0); return true },
                onPick: { model.addFiles($0); return true },
                onRemove: { model.removeFile($0) },
                onClear: { model.pendingFiles = []; model.expandedPendingDirs = [] },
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
            if let ok = model.success {
                Text(ok)
                    .font(.callout)
                    .foregroundStyle(.green)
            }

            Spacer()

            Text("只能追加文件到盘中，不能删除已刻文件 · 引擎 \(model.activeEngine ?? "自动") · v0.1")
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
        case .burning: return p.percent < 0 ? "刻录中…" : "刻录中… \(Int(p.percent))%"
        case .verifying: return p.percent < 0 ? "校验中…" : "校验中… \(Int(p.percent))%"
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

/// 待刻录列表的一行（票 #06）：顶层可删除；目录可展开查看内部层级，但内部只读。
/// 目录整体写入是刻录语义，展开仅供核对，不动 `pendingFiles`。
struct PendingEntryView: View {
    let url: URL
    let expandedDirs: Binding<Set<String>>
    let isDisabled: Bool
    let onRemove: (URL) -> Void
    let isTopLevel: Bool
    /// 层级深度：顶层 0，目录内子项逐层 +1（票 #06：与顶层条目视觉区分）。
    var depth: Int = 0

    var body: some View {
        if Self.isDirectory(url) {
            DisclosureGroup(isExpanded: Binding(
                get: { expandedDirs.wrappedValue.contains(url.path) },
                set: { expanded in
                    if expanded { expandedDirs.wrappedValue.insert(url.path) }
                    else { expandedDirs.wrappedValue.remove(url.path) }
                }
            )) {
                ForEach(Self.children(of: url), id: \.path) { child in
                    PendingEntryView(url: child,
                                     expandedDirs: expandedDirs,
                                     isDisabled: isDisabled,
                                     onRemove: onRemove,
                                     isTopLevel: false,
                                     depth: depth + 1)
                }
            } label: {
                rowContent(isDirectory: true)
            }
        } else {
            rowContent(isDirectory: false)
        }
    }

    private func rowContent(isDirectory: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: isDirectory ? "folder" : "doc")
                .font(isTopLevel ? .callout : .caption)
                .foregroundStyle(isDirectory ? Color.accentColor : Color.secondary)
            Text(url.lastPathComponent)
                .lineLimit(1).truncationMode(.middle)
                .font(isTopLevel ? .callout : .caption)
            Spacer()
            if isTopLevel {
                Button {
                    onRemove(url)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .help("从待刻录列表移除")
            }
        }
        .foregroundStyle(isTopLevel ? Color.primary : Color.secondary)
        .padding(.leading, CGFloat(depth * 16))
        .padding(.vertical, 3)
        .padding(.horizontal, 5)
        .background(isTopLevel ? Color.secondary.opacity(0.08) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }

    /// 依赖文件系统，非纯函数；放 GUI 层，不进引擎 selftest。
    private static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        return isDir.boolValue
    }

    private static func children(of url: URL) -> [URL] {
        guard isDirectory(url),
              let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return [] }
        return names.map { url.appendingPathComponent($0) }
            .sorted { a, b in
                if isDirectory(a) != isDirectory(b) { return isDirectory(a) }
                return a.lastPathComponent.localizedStandardCompare(b.lastPathComponent) == .orderedAscending
            }
    }
}

struct DropZone: View {
    let files: [URL]
    let expandedDirs: Binding<Set<String>>
    let isDisabled: Bool
    let onDrop: ([URL]) -> Bool
    let onPick: ([URL]) -> Bool
    let onRemove: (URL) -> Void
    let onClear: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            if files.isEmpty {
                Text("拖入文件 / 文件夹到这里")
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(files, id: \.path) { u in
                            PendingEntryView(url: u,
                                             expandedDirs: expandedDirs,
                                             isDisabled: isDisabled,
                                             onRemove: onRemove,
                                             isTopLevel: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 260)
                Text("目录内文件仅供查看；删除请移除整个目录。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("清空列表", action: onClear)
                        .font(.callout)
                        .disabled(isDisabled)
                    Spacer()
                }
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
            // macOS 26 实测：loadItem(forTypeIdentifier:) 对 public.file-url 返回 Data（URL 字符串）
            // 而非 URL 对象，`item as? URL` 恒 nil → 文件静默丢失；
            // loadFileRepresentation 返回临时副本（文件名字面 "file URL"，随后被清理，烧录时文件消失）
            // → 用 loadDataRepresentation 取原始路径字符串
            let group = DispatchGroup()
            let lock = NSLock()
            var urls = [URL]()
            for p in providers {
                group.enter()
                p.loadDataRepresentation(forTypeIdentifier: "public.file-url") { data, _ in
                    if let data,
                       let s = String(data: data, encoding: .utf8),
                       let url = URL(string: s) {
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
