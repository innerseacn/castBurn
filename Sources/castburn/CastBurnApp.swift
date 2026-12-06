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

// 错误转文案不在这里：引擎的 `UserText.text(for:)` 是唯一收敛点（票 #17）。

// MARK: - 应用状态

final class AppModel: ObservableObject {
    @Published var devices: [DeviceInfo] = []
    @Published var selectedBsd: String?
    @Published var discStatus: DiscStatus = DiscStatus(kind: .noDrive)
    @Published var pendingFiles: [URL] = []
    /// 待刻录列表里展开的目录（票 #06：目录内部只读展示，删除只作用于顶层）。
    @Published var expandedPendingDirs: Set<String> = []
    /// 左右分栏当前选中的顶层条目 path（票 #12）。
    @Published var selectedPending: String?
    @Published var burn: (any BurnRunning)?
    @Published var burnProgress: BurnProgress?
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
                // 「烧完给用户说什么」是纯规矩：DriveWatch.outcome（票 #18）
                if let outcome = DriveWatch.outcome(op.progress, statusSummary: op.statusSummary()) {
                    switch outcome {
                    case .succeeded(let text):
                        success = text
                        lastError = nil
                    case .failed(let text):
                        lastError = text
                        success = nil
                    }
                }
                burn = nil
                refreshDevices()
            }
        }
    }

    private func refreshDevices() {
        let previous = selectedDevice   // 取快照**之前**选中的那台：重枚举后节点会变，只能拿旧值去对（坑 19）
        devices = DiscProbe.devices()
        // 「该跟哪台设备」是纯规矩：DriveWatch.reconcile（票 #18，坑 19 的重枚举要能被断言）
        let picked = DriveWatch.reconcile(devices: devices, previous: selectedDevice)
        selectedBsd = picked.device?.bsdName
        discStatus = picked.status
    }

    /// 有刻录在飞（原名 `canBurn`，字面意思正好相反，票 #17 改名）。
    var isBurning: Bool {
        guard let op = burn else { return false }
        return !op.isFinished
    }

    /// 盘在位且设备地址可用 → 弹出按钮才该出现。
    var hasEjectableDisc: Bool {
        guard selectedBsd != nil else { return false }
        return discStatus.kind != .noDrive && discStatus.kind != .noMedia
    }

    /// 现在真能弹：上面那条 + 没有在刻 + 不在弹出中。
    /// 门控只写这一处（票 #07 就是门控漂移：模型 guard、视图显隐、按钮 .disabled 各写了一遍）。
    var canEject: Bool { hasEjectableDisc && !isBurning && !ejecting }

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
        if selectedPending == url.path { selectedPending = nil }
    }

    func selectPending(_ url: URL) {
        selectedPending = url.path
    }

    var selectedPendingItem: URL? {
        pendingFiles.first { $0.path == selectedPending }
    }

    /// 弹出光盘（票 #02 变体 C）：有挂载自动先解挂，不二次确认。
    func ejectDisc() {
        guard canEject, let bsd = selectedBsd else { return }
        runOffMain(
            onBusy: { self.ejecting = $0 },
            onError: { self.lastError = $0 },
            work: { try DiscReader.eject(bsdName: bsd) },
            onSuccess: { outcome in
                self.lastError = nil
                self.success = outcome == .unmountedAndEjected ? "光盘已解挂并弹出" : "光盘已弹出"
            })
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
            selectedPending = nil
            expandedPendingDirs = []
            lastError = nil
            success = nil
        } catch {
            lastError = UserText.text(for: error)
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
    /// 开发钩子：CASTBURN_INDEV（见 DiscReader.prepareReadTarget 的 DiscSource 判定）设置时也放行，方便对着 fixture 调 UI。
    private var canBrowse: Bool {
        model.discStatus.kind == .appendable || model.discStatus.kind == .sealed
            || ProcessInfo.processInfo.environment["CASTBURN_INDEV"] != nil
    }


    var body: some View {
        if model.showBrowser {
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

            // 浏览按 canBrowse 独立门控（CASTBURN_INDEV 无盘也可用）；弹出按 model.hasEjectableDisc 显隐、按 model.canEject 致灰。
            HStack {
                Spacer()
                if canBrowse {
                    Button("浏览光盘内容…") { model.showBrowser = true }
                        .disabled(model.isBurning)
                }
                if model.hasEjectableDisc {
                    Button("弹出光盘") { model.ejectDisc() }
                        .disabled(!model.canEject)
                }
            }

            DropZone(
                files: model.pendingFiles,
                selected: $model.selectedPending,
                expandedDirs: $model.expandedPendingDirs,
                isDisabled: model.isBurning,
                onDrop: { model.addFiles($0); return true },
                onPick: { model.addFiles($0); return true },
                onSelect: { model.selectPending($0) },
                onRemove: { model.removeFile($0) },
                onClear: { model.pendingFiles = []; model.selectedPending = nil; model.expandedPendingDirs = [] },
                startAction: { model.startBurn() }
            )

            if model.isBurning, let p = model.burnProgress {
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

    private func progressText(_ p: BurnProgress) -> String {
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

/// 左侧顶层条目行（票 #12）：点击选中，× 删除。
struct PendingListRow: View {
    let url: URL
    let isSelected: Bool
    let isDisabled: Bool
    let onSelect: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: url.hasDirectoryPath ? "folder.fill" : "doc")
                .foregroundStyle(url.hasDirectoryPath ? Color.accentColor : Color.secondary)
            Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button { onRemove() } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .disabled(isDisabled)
            .help("从待刻录列表移除")
        }
        .font(.callout)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
    }
}

/// 右侧目录树的只读行（票 #12）：递归展开，子项无删除按钮。
struct PendingTreeRow: View {
    let url: URL
    let expandedDirs: Binding<Set<String>>
    let depth: Int

    var body: some View {
        if Self.isDirectory(url) && !Self.children(of: url).isEmpty {
            DisclosureGroup(isExpanded: Binding(
                get: { expandedDirs.wrappedValue.contains(url.path) },
                set: { on in
                    if on { expandedDirs.wrappedValue.insert(url.path) }
                    else { expandedDirs.wrappedValue.remove(url.path) }
                }
            )) {
                ForEach(Self.children(of: url), id: \.path) { child in
                    PendingTreeRow(url: child, expandedDirs: expandedDirs, depth: depth + 1)
                }
            } label: {
                rowLabel
            }
        } else {
            rowLabel
        }
    }

    private var rowLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: Self.isDirectory(url) ? "folder" : "doc")
                .font(.caption)
                .foregroundStyle(Self.isDirectory(url) ? Color.accentColor : Color.secondary)
            Text(url.lastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            if !Self.isDirectory(url) {
                Text(Self.sizeText(url))
                    .font(.caption2).monospacedDigit().foregroundStyle(.tertiary)
            }
        }
        .padding(.leading, CGFloat(depth * 16))
        .padding(.vertical, 2)
    }

    /// 依赖文件系统，非纯函数；放 GUI 层，不进引擎 selftest。
    static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        return isDir.boolValue
    }

    static func children(of url: URL) -> [URL] {
        guard isDirectory(url),
              let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return [] }
        return names.map { url.appendingPathComponent($0) }
            .sorted { a, b in
                if isDirectory(a) != isDirectory(b) { return isDirectory(a) }
                return a.lastPathComponent.localizedStandardCompare(b.lastPathComponent) == .orderedAscending
            }
    }

    static func sizeText(_ url: URL) -> String {
        guard let num = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber else { return "—" }
        return ByteCountFormatter.string(fromByteCount: num.int64Value, countStyle: .file)
    }
}

/// 右侧内容面板（票 #12 变体 C）：目录显示完整树，文件显示信息。
struct PendingDetailPanel: View {
    let url: URL
    let expandedDirs: Binding<Set<String>>
    let isDisabled: Bool
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: url.hasDirectoryPath ? "folder.fill" : "doc")
                    .font(.title2)
                    .foregroundStyle(url.hasDirectoryPath ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(url.lastPathComponent).font(.title3.weight(.semibold))
                    Text(url.hasDirectoryPath
                         ? "目录 · \(PendingTreeRow.children(of: url).count) 个顶层子项"
                         : "文件 · \(PendingTreeRow.sizeText(url))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("移除", action: onRemove).font(.caption).disabled(isDisabled)
            }
            Divider()
            if url.hasDirectoryPath {
                Text("目录内容（只读，随目录整体写入）").font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(PendingTreeRow.children(of: url), id: \.path) { child in
                            PendingTreeRow(url: child, expandedDirs: expandedDirs, depth: 0)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("文件信息").font(.caption).foregroundStyle(.secondary)
                    Text("大小：\(PendingTreeRow.sizeText(url))").font(.callout)
                    Text("类型：\(url.pathExtension.isEmpty ? "无扩展名" : url.pathExtension.uppercased())")
                        .font(.callout)
                    Text("刻录时作为单个文件写入，盘内保留原文件名。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
    }
}

struct DropZone: View {
    let files: [URL]
    let selected: Binding<String?>
    let expandedDirs: Binding<Set<String>>
    let isDisabled: Bool
    let onDrop: ([URL]) -> Bool
    let onPick: ([URL]) -> Bool
    let onSelect: (URL) -> Void
    let onRemove: (URL) -> Void
    let onClear: () -> Void

    private var selectedItem: URL? { files.first { $0.path == selected.wrappedValue } }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                // 左：顶层条目清单
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("待刻录（\(files.count)）")
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Spacer()
                    }
                    if files.isEmpty {
                        Text("拖入文件 / 文件夹到这里")
                            .font(.callout).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(files, id: \.path) { u in
                                    PendingListRow(url: u,
                                                   isSelected: selected.wrappedValue == u.path,
                                                   isDisabled: isDisabled,
                                                   onSelect: { onSelect(u) },
                                                   onRemove: { onRemove(u) })
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    Button("选择文件…") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = true
                        panel.canChooseDirectories = true
                        panel.allowsMultipleSelection = true
                        if panel.runModal() == .OK {
                            onPick(panel.urls)
                        }
                    }
                    .font(.caption)
                    .disabled(isDisabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // 右：选中项内容面板（票 #12 变体 C）
                Group {
                    if let item = selectedItem {
                        PendingDetailPanel(url: item,
                                           expandedDirs: expandedDirs,
                                           isDisabled: isDisabled,
                                           onRemove: { onRemove(item) })
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "hand.point.left").font(.title2).foregroundStyle(.tertiary)
                            Text("从左侧选择条目查看内容").font(.callout).foregroundStyle(.secondary)
                            Text("目录内容只读，随目录整体写入。").font(.caption2).foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.secondary.opacity(0.05)))
            }
            .frame(minHeight: 220)

            HStack {
                Button("清空列表", action: onClear)
                    .font(.callout)
                    .disabled(isDisabled || files.isEmpty)
                Spacer()
                Button("拷贝到光盘") { startAction?() }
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
        .commands {
            CommandMenu("帮助") {
                Button("关于 castBurn") {
                    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "未知版本"
                    let alert = NSAlert()
                    alert.messageText = "castBurn \(version)"
                    alert.informativeText = "版本 \(version)"
                    alert.alertStyle = .informational
                    alert.addButton(withTitle: "好")
                    alert.runModal()
                }
            }
        }
    }
}
