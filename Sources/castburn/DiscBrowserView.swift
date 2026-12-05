// DiscBrowserView.swift — 读盘浏览器：绕过「macOS 只挂第一个 session」，看/取任意 session 的内容
//
// 交互（与用户确认过的方向）：
//  - 单列表 + 面包屑路径；顶部 session 切换器，缺省最新
//  - 选中文件/文件夹后导出到本地（保留原目录结构）
//  - 盘已挂载时先提示解挂（macOS 挂载状态只映射被选中的 session）
//  - xorriso 缺失时给出 brew 安装命令
//
// 解析与子进程全在引擎（CastBurnEngine.DiscReader）；本视图不 import DiscRecording。

import SwiftUI
import AppKit
import CastBurnEngine

final class DiscBrowserModel: ObservableObject {
    @Published var sessions: [DiscSession] = []
    @Published var selectedSession: Int?
    /// 当前 session 的全量扁平树（根在前）
    @Published var entries: [DiscEntry] = []
    @Published var currentPath = "/"
    @Published var selection: Set<String> = []
    @Published var mountedAt: [String] = []
    /// 用户收起了「已挂载」提示（票 #03）；顶栏仍保留「解挂」入口。
    @Published var mountedHintDismissed = false
    @Published var busy = false
    @Published var error: String?
    @Published var statusLine: String?
    /// 设备模式：readcd 转临时镜像的进度（0…1）；nil = 非 dump 阶段（镜像目标直读）。
    @Published var readPercent: Double?

    let bsdName: String?
    private var target: DiscReader.ReadTarget?

    init(bsdName: String?) {
        self.bsdName = bsdName
    }

    var xorrisoAvailable: Bool { DiscReader.available }

    /// 当前路径下的子项：文件夹在前，再按名字排序。
    var visibleEntries: [DiscEntry] {
        entries
            .filter { $0.parent == currentPath }
            .sorted { a, b in
                if a.isDirectory != b.isDirectory { return a.isDirectory }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
    }

    /// 面包屑：("/", "sub", "b") 逐段可点。
    var breadcrumbs: [(name: String, path: String)] {
        guard currentPath != "/" else { return [("/", "/")] }
        var result: [(String, String)] = [("/", "/")]
        var prefix = ""
        for part in currentPath.split(separator: "/") {
            prefix += "/\(part)"
            result.append((String(part), prefix))
        }
        return result
    }

    func refreshMounted() {
        guard let bsd = bsdName else { mountedAt = []; return }
        mountedAt = DiscReader.mountedVolumes(bsdName: bsd)
    }

    /// 弹出光盘（票 #02 变体 C）：有挂载自动先解挂；成功回调关浏览器（盘没了，内容过期）。
    func eject(onDone: @escaping (Bool) -> Void) {
        guard let bsd = bsdName, !busy else { return }
        busy = true
        error = nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                _ = try DiscReader.eject(bsdName: bsd)
                DispatchQueue.main.async {
                    self?.busy = false
                    onDone(true)
                }
            } catch {
                DispatchQueue.main.async {
                    self?.busy = false
                    self?.error = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                    onDone(false)
                }
            }
        }
    }

    /// 首次进入 / 手动刷新：列 session（默认最新）并读其目录树。
    func load() {
        guard !busy else { return }
        busy = true
        error = nil
        statusLine = nil
        readPercent = nil
        refreshMounted()
        let bsd = bsdName
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                // 设备盘先经 readcd 转临时镜像（brew xorriso 无 MMC 后端，见 DiscImage.swift）
                let target = try DiscReader.prepareReadTarget(bsd) { p in
                    DispatchQueue.main.async { self?.readPercent = p }
                }
                let sessions = target.sessions
                var entries: [DiscEntry] = []
                if let idx = DiscReader.defaultSessionIndex(in: sessions),
                   let session = sessions.first(where: { $0.index == idx }) {
                    entries = try DiscReader.entries(target: target.path, startLba: session.startSector)
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.target = target
                    self.sessions = sessions
                    self.selectedSession = DiscReader.defaultSessionIndex(in: sessions)
                    self.entries = entries
                    self.currentPath = "/"
                    self.selection = []
                    self.busy = false
                    self.readPercent = nil
                    if sessions.isEmpty {
                        self.error = "盘上没有可读的 session（可能是空白盘或未解挂）"
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.busy = false
                    self.readPercent = nil
                    self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                }
            }
        }
    }

    /// 切换 session：重读该 session 的树。
    func select(session: Int) {
        guard !busy, let target else { return }
        busy = true
        error = nil
        statusLine = nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                guard let sel = self?.sessions.first(where: { $0.index == session }) else {
                    throw EngineError.discReadFailed("session \(session) 不存在")
                }
                let entries = try DiscReader.entries(target: target.path, startLba: sel.startSector)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.selectedSession = session
                    self.entries = entries
                    self.currentPath = "/"
                    self.selection = []
                    self.busy = false
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.busy = false
                    self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                }
            }
        }
    }

    func enter(_ entry: DiscEntry) {
        guard entry.isDirectory else { return }
        currentPath = entry.path
        selection = []
    }

    /// 解挂按钮：解挂成功后就地重读（macOS 约 1s 内可能自动重挂，读失败会如实报错）。
    func unmount() {
        guard let bsd = bsdName else { return }
        busy = true
        error = nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try DiscReader.unmountDisk(bsdName: bsd)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.busy = false
                    self.refreshMounted()
                    self.load()
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.busy = false
                    self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                }
            }
        }
    }

    /// 导出选中项：选本地目录 → 同构拷出。
    func exportSelected() {
        guard !selection.isEmpty, let target, let session = selectedSession,
              let sel = sessions.first(where: { $0.index == session }), !busy else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "导出到这里"
        panel.message = "选择导出目标文件夹"
        guard panel.runModal() == .OK, let dest = panel.urls.first else { return }
        busy = true
        error = nil
        statusLine = nil
        let items = selection.sorted()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try DiscReader.extract(target: target.path, startLba: sel.startSector, items: items, to: dest.path)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.busy = false
                    self.statusLine = "已导出 \(items.count) 项 → \(dest.path)"
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.busy = false
                    self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                }
            }
        }
    }

    /// "2026.10.16.104241" → "2026-10-16 10:42"
    func formatStamp(_ stamp: String?) -> String {
        guard let stamp else { return "" }
        let p = stamp.split(separator: ".")
        guard p.count == 4, p[3].count == 6 else { return stamp }
        let t = p[3]
        let hh = t.prefix(2)
        let mm = t.dropFirst(2).prefix(2)
        return "\(p[0])-\(p[1])-\(p[2]) \(hh):\(mm)"
    }

    func sizeText(_ entry: DiscEntry) -> String {
        entry.isDirectory ? "" : ByteCountFormatter.string(fromByteCount: entry.sizeBytes, countStyle: .file)
    }
}

struct DiscBrowserView: View {
    @StateObject private var model: DiscBrowserModel
    let onClose: () -> Void

    init(bsdName: String?, onClose: @escaping () -> Void) {
        _model = StateObject(wrappedValue: DiscBrowserModel(bsdName: bsdName))
        self.onClose = onClose
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("返回刻录") { onClose() }
                Spacer()
                if model.busy {
                    ProgressView().controlSize(.small)
                    if let p = model.readPercent {
                        Text("读取中 \(Int(p * 100))%")
                            .font(.footnote)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                Button("刷新") { model.load() }
                    .disabled(model.busy && model.sessions.isEmpty)
                // 挂载态的解挂入口：提示条收起后仍可用；盘挂着时读后续 session 需要先解挂（坑 32）。
                if !model.mountedAt.isEmpty {
                    Button("解挂") { model.unmount() }
                        .disabled(model.busy)
                        .help("解挂光盘并重读（macOS 只显示第一个 session）")
                }
                Button("弹出光盘") {
                    model.eject { ok in
                        if ok { onClose() }
                    }
                }
                .disabled(model.busy)
            }

            if !model.xorrisoAvailable {
                notice("读盘需要 xorriso（未安装）。安装命令：", mono: "brew install xorriso", copy: "brew install xorriso")
            } else if let err = model.error {
                notice(err, tint: .red)
            } else if model.sessions.isEmpty {
                VStack(spacing: 8) {
                    if model.busy {
                        if let p = model.readPercent {
                            ProgressView(value: p)
                                .frame(width: 260)
                            Text("正在读取光盘数据（首次需生成临时镜像）… \(Int(p * 100))%")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else {
                            ProgressView("正在读取光盘…")
                        }
                    } else {
                        Text("盘上没有可读的 session。").foregroundStyle(.secondary)
                        Text("若盘刚刻过，试试「刷新」；读取需要独占驱动器，失败时会自动解挂并重读。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Picker("session", selection: Binding(
                    get: { model.selectedSession ?? model.sessions.last?.index ?? 0 },
                    set: { model.select(session: $0) }
                )) {
                    ForEach(model.sessions, id: \.index) { s in
                        Text("session \(s.index) · \(s.volumeId ?? "无卷标") · 扇区 \(s.startSector)\(s.sizeSectors.map { "（\($0)s）" } ?? "")")
                            .tag(s.index)
                    }
                }
                .pickerStyle(.menu)
                .disabled(model.busy)

                if !model.mountedAt.isEmpty && !model.mountedHintDismissed {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                        Text("光盘已挂载为 \(model.mountedAt.joined(separator: "、"))；macOS 只显示第一个 session，读后续 session 前需要先解挂。")
                            .font(.callout)
                        Spacer()
                        Button("解挂并重读") { model.unmount() }
                            .disabled(model.busy)
                        Button {
                            model.mountedHintDismissed = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("收起提示（顶栏「解挂」仍可用）")
                        .accessibilityLabel("不再提示")
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
                }

                breadcrumb

                List(selection: $model.selection) {
                    if model.visibleEntries.isEmpty {
                        Text("（空文件夹）").foregroundStyle(.secondary)
                    }
                    ForEach(model.visibleEntries, id: \.path) { entry in
                        row(entry)
                            .tag(entry.path)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) {
                                if entry.isDirectory {
                                    model.enter(entry)
                                } else {
                                    model.selection = [entry.path]
                                }
                            }
                    }
                }
                .frame(minHeight: 220)

                HStack {
                    Text("\(model.visibleEntries.count) 项 · 双击文件夹进入 · 可多选后导出")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let line = model.statusLine {
                        Text(line).font(.footnote).foregroundStyle(.secondary)
                    }
                    Button("导出选中项…") { model.exportSelected() }
                        .disabled(model.selection.isEmpty || model.busy)
                }
            }

            Text("盘上每个 session 都是一份完整快照，切换 session 看的就是那一刻的全部内容。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(minWidth: 560, minHeight: 420)
        .onAppear { model.load() }
    }

    // MARK: - 局部构件

    private func row(_ entry: DiscEntry) -> some View {
        HStack(spacing: 8) {
            Image(systemName: entry.isDirectory ? "folder" : "doc")
                .foregroundStyle(entry.isDirectory ? Color.accentColor : Color.secondary)
            Text(entry.name).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(model.sizeText(entry))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Text(model.formatStamp(entry.mtimeUTC))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .font(.callout)
    }

    private var breadcrumb: some View {
        HStack(spacing: 4) {
            ForEach(Array(model.breadcrumbs.enumerated()), id: \.offset) { idx, crumb in
                if idx > 0 {
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Button(crumb.name) {
                    model.currentPath = crumb.path
                    model.selection = []
                }
                .buttonStyle(.link)
                .font(.callout)
            }
            Spacer()
        }
    }

    private func notice(_ text: String, mono: String? = nil, copy: String? = nil, tint: Color = .secondary) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(text)
                .font(.callout)
                .foregroundStyle(tint)
            if let mono {
                Text(mono)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
            }
            if let copy {
                Button("拷贝命令") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(copy, forType: .string)
                }
            }
            Spacer()
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
    }
}
