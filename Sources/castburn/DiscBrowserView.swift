// DiscBrowserView.swift — 读盘浏览器：绕过「macOS 只挂第一个 session」，看/取任意 session 的内容
//
// 交互（与用户确认过的方向）：
//  - 默认「合并视图」：多个 session 按路径合并，一个路径只显示最新版本，旧版本可展开（票 #04 变体 B）
//  - 「按 session 查看」保留原 session 切换器 + 单 session 完整快照（精确模式）
//  - 选中文件/文件夹后导出到本地（保留原目录结构）；合并视图可选把旧版本放进 旧版本/session-N/
//  - 盘已挂载时先提示解挂（macOS 挂载状态只映射被选中的 session）
//  - xorriso 缺失时给出 brew 安装命令
//
// 解析与子进程全在引擎（CastBurnEngine.DiscReader）；本视图不 import DiscRecording。

import SwiftUI
import AppKit
import CastBurnEngine

enum DiscBrowserMode: Int {
    case merged = 0
    case session = 1
}


final class DiscBrowserModel: ObservableObject {
    @Published var sessions: [DiscSession] = []
    @Published var selectedSession: Int?
    @Published var mode: DiscBrowserMode = .merged
    /// 每个 session 的全量扁平树（根在前）；load 时一次读全，session 切换不再是磁盘 IO。
    @Published private(set) var sessionEntries: [Int: [DiscEntry]] = [:]
    @Published var currentPath = "/"
    @Published var selection: Set<String> = []
    @Published var mountedAt: [String] = []
    /// 用户收起了「已挂载」提示（票 #03）；顶栏仍保留「解挂」入口。
    @Published var mountedHintDismissed = false
    /// 合并视图：显示/隐藏被覆盖的旧版本（默认隐藏），逐行也可单独展开。
    @Published var showOldVersions = false
    @Published var expanded: Set<String> = []
    /// 合并视图导出时是否带上被覆盖的旧版本（放进 旧版本/session-N/）。
    @Published var includeOldInExport = false
    @Published var busy = false
    @Published var error: String?
    @Published var statusLine: String?
    /// 设备模式：生成读盘镜像的进度（0…1）；nil = 非取字节阶段（镜像目标直读）。
    @Published var readPercent: Double?
    /// 逐 session 读取时的进度文案。
    @Published var loadDetail: String?
    @Published private(set) var failedSessions: [Int] = []

    /// 合并视图（引擎模块，票 #04 变体 B）：load 读完后一次构建，导航与导出都只查它。
    private var view = MergedDiscView()

    let bsdName: String?
    private var target: DiscReader.ReadTarget?

    init(bsdName: String?) {
        self.bsdName = bsdName
    }

    var xorrisoAvailable: Bool { DiscReader.available }

    // MARK: - 查询

    /// 当前 session 的扁平树（session 模式用）。
    var entries: [DiscEntry] {
        guard let s = selectedSession else { return [] }
        return sessionEntries[s] ?? []
    }

    /// 当前 session、当前路径下的子项：文件夹在前，再按名字排序。
    var visibleEntries: [DiscEntry] {
        entries
            .filter { $0.parent == currentPath }
            .sorted(by: MergedDiscView.entryOrder)
    }

    /// 合并视图当前路径下的子项：路径取所有 session 的并集，每行只显示最新版本。
    /// 合并视图当前路径下的子项：路径取所有 session 的并集，每行只显示最新版本。
    var mergedVisible: [MergedDiscChild] {
        view.children(of: currentPath)
    }

    var currentItemCount: Int {
        mode == .merged ? mergedVisible.count : visibleEntries.count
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


    // MARK: - 加载

    func refreshMounted() {
        guard let bsd = bsdName else { mountedAt = []; return }
        mountedAt = DiscReader.mountedVolumes(bsdName: bsd)
    }

    /// 后台执行 + 主线程回写的样板在 `runOffMain`（RunOffMain.swift，票 #17）；这里只接本模型的状态字段。
    /// 整条链强持有 self：状态要写回、导出/弹出要跑完，不能中途因 self 释放丢回调。
    private func runBackground<Result>(
        clearStatus: Bool = true,
        cleanup: @escaping () -> Void = {},
        work: @escaping () throws -> Result,
        onSuccess: @escaping (Result) -> Void,
        onFailure: (() -> Void)? = nil
    ) {
        if clearStatus { statusLine = nil }
        runOffMain(
            onBusy: { self.busy = $0 },
            onError: { msg in
                self.error = msg
                if msg != nil { onFailure?() }
            },
            onFinish: cleanup,
            work: work,
            onSuccess: onSuccess)
    }

    /// 首次进入 / 手动刷新：列 session 并读入全部 session 的目录树，建立合并索引。
    func load() {
        guard !busy else { return }
        readPercent = nil
        loadDetail = "正在准备光盘镜像…"
        refreshMounted()
        let bsd = bsdName
        runBackground(cleanup: {
            self.readPercent = nil
            self.loadDetail = nil
        }, work: {
            // 设备盘先分段直读拼成读盘镜像（brew xorriso 无 MMC 后端，见 DiscMirror.swift）
            let target = try DiscReader.prepareReadTarget(bsd) { p in
                DispatchQueue.main.async { self.readPercent = p }
            }
            var allEntries: [Int: [DiscEntry]] = [:]
            var failed: [Int] = []
            for (i, session) in target.sessions.enumerated() {
                DispatchQueue.main.async {
                    self.loadDetail = "读取 session \(session.index)（\(i + 1)/\(target.sessions.count)）…"
                }
                do {
                    allEntries[session.index] = try DiscReader.entries(target: target.path, startLba: session.startSector)
                } catch {
                    failed.append(session.index)
                }
            }
            return (target, allEntries, failed)
        }, onSuccess: { result in
            let (target, allEntries, failed) = result
            self.target = target
            self.sessions = target.sessions
            self.sessionEntries = allEntries
            self.failedSessions = failed
            self.view = MergedDiscView(sessions: target.sessions, entriesBySession: allEntries)
            // 缺省最新；最新 session 读取失败时退到次新的可用 session。
            self.selectedSession = target.sessions
                .filter { allEntries[$0.index] != nil }
                .map(\.index)
                .max()
            self.currentPath = "/"
            self.selection = []
            self.expanded = []
            self.showOldVersions = false
            self.includeOldInExport = false
            if target.sessions.isEmpty {
                self.error = "盘上没有可读的 session（可能是空白盘或未解挂）"
            } else if failed.count == target.sessions.count {
                self.error = "所有 session 的目录树都读取失败（扇区起点可能不对）"
            }
        })
    }


    /// 按 session 查看时切换：只用已缓存的树，不再重读（load 时已读全）。
    func select(session: Int) {
        guard !busy, sessionEntries[session] != nil else { return }
        selectedSession = session
        currentPath = "/"
        selection = []
        statusLine = nil
    }

    func setMode(_ newMode: DiscBrowserMode) {
        guard mode != newMode else { return }
        mode = newMode
        currentPath = "/"
        selection = []
        expanded = []
        showOldVersions = false
        includeOldInExport = false
        statusLine = nil
    }

    func enter(_ path: String) {
        currentPath = path
        selection = []
    }

    func toggleExpanded(_ path: String) {
        if expanded.contains(path) { expanded.remove(path) } else { expanded.insert(path) }
    }

    /// 弹出光盘（票 #02 变体 C）：有挂载自动先解挂；成功回调关浏览器（盘没了，内容过期）。
    func eject(onDone: @escaping (Bool) -> Void) {
        guard let bsd = bsdName, !busy else { return }
        runBackground(clearStatus: false, work: {
            _ = try DiscReader.eject(bsdName: bsd)
        }, onSuccess: { _ in
            onDone(true)
        }, onFailure: {
            onDone(false)
        })
    }

    /// 解挂按钮：解挂成功后就地重读（macOS 约 1s 内可能自动重挂，读失败会如实报错）。
    func unmount() {
        guard let bsd = bsdName, !busy else { return }
        runBackground(work: {
            try DiscReader.unmountDisk(bsdName: bsd)
        }, onSuccess: { _ in
            self.refreshMounted()
            self.load()
        })
    }

    // MARK: - 导出

    /// 选导出目标文件夹；用户取消 → nil。
    private func chooseExportDestination(message: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "导出到这里"
        panel.message = message
        guard panel.runModal() == .OK, let dest = panel.urls.first else { return nil }
        return dest.path
    }

    /// 执行导出计划：合并视图与「按 session 查看」共用这一条路径（计划由引擎给，含 session 起点扇区）。
    private func runExport(_ jobs: [DiscExportJob], target: DiscReader.ReadTarget, to dest: String) {
        let total = jobs.reduce(0) { $0 + $1.paths.count }
        runBackground(work: {
            for job in jobs {
                let dir = job.subdir.isEmpty
                    ? dest
                    : (dest as NSString).appendingPathComponent(job.subdir)
                try DiscReader.extract(target: target.path, startLba: job.startLba, items: job.paths, to: dir)
            }
        }, onSuccess: { _ in
            self.statusLine = "已导出 \(total) 项 → \(dest)"
        })
    }

    /// 合并视图导出：最新版本按原路径导出；被覆盖版本（可选）进 旧版本/session-N/，不冲突覆盖。
    func exportMerged() {
        guard !selection.isEmpty, let target, !busy else { return }
        let jobs = view.exportPlan(selecting: selection, includeOldVersions: includeOldInExport)
        guard !jobs.isEmpty else { return }
        guard let dest = chooseExportDestination(
            message: "选择导出目标文件夹（最新版本按原路径；旧版本按 session 分目录）") else { return }
        runExport(jobs, target: target, to: dest)
    }

    /// 按 session 查看的导出：当前 session、选中项同构拷出。
    func exportSelected() {
        guard !selection.isEmpty, let target, let session = selectedSession, !busy else { return }
        guard let lba = view.startLba(for: session) else { return }
        let jobs = DiscExportPlan.session(session: session, startLba: lba, selection: selection)
        guard !jobs.isEmpty else { return }
        guard let dest = chooseExportDestination(message: "选择导出目标文件夹") else { return }
        runExport(jobs, target: target, to: dest)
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
                    Text(model.loadDetail ?? "读取中…")
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    if let p = model.readPercent {
                        Text("\(Int(p * 100))%")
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
                .disabled(model.busy || model.bsdName == nil)
                .help(model.bsdName == nil
                      ? "当前为镜像/开发钩子模式，没有真实光驱可弹出"
                      : "弹出光盘（挂载时自动先解挂）")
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
                Picker("视图", selection: Binding(
                    get: { model.mode },
                    set: { model.setMode($0) }
                )) {
                    Text("合并视图").tag(DiscBrowserMode.merged)
                    Text("按 session 查看").tag(DiscBrowserMode.session)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 320)
                .disabled(model.busy)

                // 读取失败的 session 不进 Picker，也不静默缺失：提示常驻，不随 statusLine 清空。
                if !model.failedSessions.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                        Text("读取失败的 session \(model.failedSessions.map { "S\($0)" }.joined(separator: "、")) 已跳过，其内容不会出现在视图中。")
                            .font(.callout)
                        Spacer()
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
                }

                if model.mode == .session {
                    Picker("session", selection: Binding(
                        get: { model.selectedSession ?? model.sessions.last?.index ?? 0 },
                        set: { model.select(session: $0) }
                    )) {
                        ForEach(model.sessions.filter { !model.failedSessions.contains($0.index) }, id: \.index) { s in
                            Text("session \(s.index) · \(s.volumeId ?? "无卷标") · 扇区 \(s.startSector)\(s.sizeSectors.map { "（\($0)s）" } ?? "")")
                                .tag(s.index)
                        }
                    }
                    .pickerStyle(.menu)
                    .disabled(model.busy)
                }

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

                if model.mode == .merged {
                    HStack(spacing: 10) {
                        Text("同一路径只显示最新 session 的版本；被覆盖的旧版本可展开查看。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Toggle("显示旧版本", isOn: $model.showOldVersions)
                            .toggleStyle(.checkbox)
                            .font(.callout)
                    }
                }

                List(selection: $model.selection) {
                    if model.mode == .merged {
                        if model.mergedVisible.isEmpty {
                            Text("（空文件夹）").foregroundStyle(.secondary)
                        }
                        ForEach(model.mergedVisible) { child in
                            mergedRow(child)
                                .tag(child.path)
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) {
                                    if child.isDirectory { model.enter(child.path) }
                                }
                            if model.showOldVersions || model.expanded.contains(child.path) {
                                ForEach(child.olderVersions) { old in
                                    oldVersionRow(old, latestSession: child.latestSession)
                                }
                            }
                        }
                    } else {
                        if model.visibleEntries.isEmpty {
                            Text("（空文件夹）").foregroundStyle(.secondary)
                        }
                        ForEach(model.visibleEntries, id: \.path) { entry in
                            row(entry)
                                .tag(entry.path)
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) {
                                    if entry.isDirectory {
                                        model.enter(entry.path)
                                    } else {
                                        model.selection = [entry.path]
                                    }
                                }
                        }
                    }
                }
                .frame(minHeight: 220)

                HStack {
                    Text("\(model.currentItemCount) 项 · 双击文件夹进入 · 可多选后导出")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let line = model.statusLine {
                        Text(line).font(.footnote).foregroundStyle(.secondary)
                    }
                    if model.mode == .merged {
                        Toggle("导出含旧版本", isOn: $model.includeOldInExport)
                            .toggleStyle(.checkbox)
                            .font(.footnote)
                            .help("旧版本导出到 旧版本/session-N/，不覆盖最新版本")
                    }
                    Button("导出选中项…") {
                        if model.mode == .merged { model.exportMerged() } else { model.exportSelected() }
                    }
                    .disabled(model.selection.isEmpty || model.busy)
                }
            }

            Text(model.mode == .merged
                 ? "合并视图按路径取最新版本；切到「按 session 查看」可回到任意 session 的完整快照。"
                 : "盘上每个 session 都是一份完整快照，切换 session 看的就是那一刻的全部内容。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(minWidth: 640, minHeight: 460)
        .onAppear { model.load() }
    }

    // MARK: - 局部构件

    /// 合并视图行：每个路径只显示最新版本，旧版本折叠为「N 个版本」。
    private func mergedRow(_ child: MergedDiscChild) -> some View {
        HStack(spacing: 8) {
            Image(systemName: child.isDirectory ? "folder" : "doc")
                .foregroundStyle(child.isDirectory ? Color.accentColor : Color.secondary)
            Text(child.name).lineLimit(1).truncationMode(.middle)

            Text("S\(child.latestSession)")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.accentColor.opacity(0.15)))

            if child.versions.count > 1 {
                Button("\(child.versions.count) 个版本") {
                    model.toggleExpanded(child.path)
                }
                .buttonStyle(.link)
                .font(.caption)
                .help("展开/收起被覆盖的旧版本")
            }
            Spacer()
            Text(model.sizeText(child.latest))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Text(model.formatStamp(child.latest.mtimeUTC))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .font(.callout)
    }

    private func oldVersionRow(_ old: MergedDiscVersion, latestSession: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.turn.down.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Text("S\(old.session) 被 S\(latestSession) 覆盖")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(model.sizeText(old.entry))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Text(model.formatStamp(old.entry.mtimeUTC))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.leading, 44)
    }

    /// session 模式行（原样保留）。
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
