// MergedDiscView.swift — 合并视图（票 #04 变体 B「最新覆盖的扁平合并」）：
// 多个 session 的扁平目录树按路径合并，一个路径只显一行的最新版本，被覆盖的版本折叠。
//
// 为什么在引擎里而不是视图里：「session 号最大的那版胜出」是产品语义（票 #04 的答案），不是展示细节。
// 它原先长在 GUI（DiscBrowserModel.rebuildMergedIndex / mergedVisible / exportMerged）里，
// 而 selftest 只链 CastBurnEngine —— 合并与导出计划这条最容易被追刻改动打中的逻辑，一条断言都碰不到。
//
// 本文件不碰 IO：输入是各 session 已经读好的扁平树（DiscReader.entries 的结果），
// 输出是当前路径下的行集合 + 导出计划（带 session 起始扇区）。执行导出仍由调用方走 DiscReader.extract。

import Foundation

/// 一个路径在某一个 session 里的版本。
public struct MergedDiscVersion: Identifiable, Equatable, Sendable {
    public let session: Int
    public let entry: DiscEntry

    public var id: Int { session }

    public init(session: Int, entry: DiscEntry) {
        self.session = session
        self.entry = entry
    }
}

/// 合并视图里的一行：路径 + 胜出版（session 号最大者）+ 该路径的全部版本。
public struct MergedDiscChild: Identifiable, Equatable, Sendable {
    public let path: String
    public let name: String
    public let latest: DiscEntry
    public let latestSession: Int
    public let versions: [MergedDiscVersion]

    public var id: String { path }
    public var isDirectory: Bool { latest.isDirectory }

    /// 被覆盖的版本（胜出版以外的那些）。
    public var olderVersions: [MergedDiscVersion] { versions.filter { $0.session != latestSession } }

    public init(path: String, name: String, latest: DiscEntry, latestSession: Int, versions: [MergedDiscVersion]) {
        self.path = path
        self.name = name
        self.latest = latest
        self.latestSession = latestSession
        self.versions = versions
    }
}

/// 导出计划里的一个 job：从哪个 session（起始扇区）取哪些盘内路径，放进目标下的哪个子目录。
public struct DiscExportJob: Equatable, Sendable {
    public let session: Int
    /// xorriso `-load lba` 的参数（session 起点扇区）
    public let startLba: Int
    /// "" = 直接放目标根；被覆盖版本 → 旧版本/session-N
    public let subdir: String
    public let paths: [String]

    public init(session: Int, startLba: Int, subdir: String, paths: [String]) {
        self.session = session
        self.startLba = startLba
        self.subdir = subdir
        self.paths = paths
    }
}

public enum DiscExportPlan {
    /// 被覆盖版本落到目标下的子目录名。这个盘外布局是票 #04 答案的一部分，所以由引擎命名。
    public static func oldVersionsSubdir(session: Int) -> String { "旧版本/session-\(session)" }

    /// 单 session 导出计划（「按 session 查看」模式）：一个 job、无子目录。
    public static func session(session: Int, startLba: Int, selection: Set<String>) -> [DiscExportJob] {
        let paths = withoutNestedDuplicates(selection.sorted())
        return paths.isEmpty ? [] : [DiscExportJob(session: session, startLba: startLba, subdir: "", paths: paths)]
    }

    /// 同一 job 内去嵌套：选了目录就不必再单独提它下面的选中项。
    /// xorriso 提目录时已经含子项，留着既重复提取，又让「已导出 N 项」虚高。
    static func withoutNestedDuplicates(_ sortedPaths: [String]) -> [String] {
        var kept: [String] = []
        var keptSet = Set<String>()
        for path in sortedPaths {
            if hasKeptAncestor(path, in: keptSet) { continue }
            kept.append(path)
            keptSet.insert(path)
        }
        return kept
    }

    /// path 的某个祖先目录（根除外）已在集合里？
    private static func hasKeptAncestor(_ path: String, in kept: Set<String>) -> Bool {
        var dir = parent(of: path)
        while let current = dir, current != "/" {
            if kept.contains(current) { return true }
            dir = parent(of: current)
        }
        return false
    }

    private static func parent(of path: String) -> String? {
        guard path != "/" else { return nil }
        let p = (path as NSString).deletingLastPathComponent
        return p.isEmpty ? "/" : p
    }
}

/// 合并视图：一次构建（读盘完成后），之后按路径查子项与版本。
public struct MergedDiscView: Sendable {
    /// 路径 → 各 session 的版本，按 session 升序（最后一个 = 胜出版）
    private let versionsByPath: [String: [MergedDiscVersion]]
    /// 父路径 → 所有 session 里的子路径并集（展示顺序在查询时决定）
    private let childrenByParent: [String: [String]]
    /// session 序号 → 起始扇区（导出计划要带 lba）
    private let lbaBySession: [Int: Int]

    /// - Parameters:
    ///   - sessions: 盘上的 session 清单（`DiscReader.prepareReadTarget` 的结果），提供 lba
    ///   - entriesBySession: 每个 session 的全量扁平树（`DiscReader.entries` 的结果）；
    ///     读取失败的 session 不出现在这里，因此不参与合并，也不会让视图报错
    public init(sessions: [DiscSession] = [], entriesBySession: [Int: [DiscEntry]] = [:]) {
        var versions: [String: [MergedDiscVersion]] = [:]
        var children: [String: Set<String>] = [:]
        for (session, entries) in entriesBySession {
            for entry in entries {
                versions[entry.path, default: []].append(MergedDiscVersion(session: session, entry: entry))
                if let parent = entry.parent {
                    children[parent, default: []].insert(entry.path)
                }
            }
        }
        for key in versions.keys { versions[key]?.sort { $0.session < $1.session } }
        versionsByPath = versions
        childrenByParent = children.mapValues { Array($0) }
        lbaBySession = Dictionary(sessions.map { ($0.index, $0.startSector) },
                                  uniquingKeysWith: { first, _ in first })
    }

    /// 列表顺序：文件夹在前，其余按名字自然序。合并视图与「按 session 查看」共用（票 #04）。
    public static func entryOrder(_ a: DiscEntry, _ b: DiscEntry) -> Bool {
        if a.isDirectory != b.isDirectory { return a.isDirectory }
        return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }

    /// 某路径下的子项：路径取所有 session 的并集，每行只显示胜出版。
    /// 类型冲突（同一路径在旧 session 是目录、更新的 session 里是文件）由胜出版说了算：
    /// 胜出版是文件 → 这个路径没有子项（「按 session 查看」仍能看到旧 session 里的那棵子树）。
    public func children(of path: String) -> [MergedDiscChild] {
        if let winner = versionsByPath[path]?.last, !winner.entry.isDirectory { return [] }
        return (childrenByParent[path] ?? []).compactMap { child in
            guard let versions = versionsByPath[child], let latest = versions.last else { return nil }
            return MergedDiscChild(path: child,
                                   name: latest.entry.name,
                                   latest: latest.entry,
                                   latestSession: latest.session,
                                   versions: versions)
        }
        .sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// 某路径的全部版本（按 session 升序）；盘上没有这个路径时为空。
    public func versions(of path: String) -> [MergedDiscVersion] {
        versionsByPath[path] ?? []
    }
    /// 某路径下的所有文件路径（不含目录，递归）；用于「全部导出」，逐文件取各 session 的最新版。
    public func allFiles(under path: String) -> Set<String> {
        let prefix = path == "/" ? "/" : path + "/"
        return Set(versionsByPath.compactMap { (p, versions) in
            guard let latest = versions.last, !latest.entry.isDirectory else { return nil }
            guard p == "/" || p.hasPrefix(prefix) else { return nil }
            return p
        })
    }

    /// session 的起始扇区；清单里没有这个 session 时为 nil。
    public func startLba(for session: Int) -> Int? {
        lbaBySession[session]
    }

    /// 合并视图的导出计划：最新版本按原路径从它胜出的那个 session 取；
    /// 被覆盖版本（可选）从各自 session 取，放进 旧版本/session-N/，不与新版冲突。
    /// 选中但盘上已查不到的路径直接跳过（选择集在重读后可能过期）。
    public func exportPlan(selecting selection: Set<String>, includeOldVersions: Bool) -> [DiscExportJob] {
        var latestBySession: [Int: [String]] = [:]
        var oldBySession: [Int: [String]] = [:]
        for path in selection.sorted() {
            guard let versions = versionsByPath[path], let latest = versions.last else { continue }
            latestBySession[latest.session, default: []].append(path)
            if includeOldVersions {
                for old in versions.dropLast() {
                    oldBySession[old.session, default: []].append(path)
                }
            }
        }
        var jobs: [DiscExportJob] = []
        for (session, paths) in latestBySession.sorted(by: { $0.key < $1.key }) {
            guard let lba = lbaBySession[session] else { continue }
            let items = DiscExportPlan.withoutNestedDuplicates(paths)
            if items.isEmpty { continue }
            jobs.append(DiscExportJob(session: session, startLba: lba, subdir: "", paths: items))
        }
        for (session, paths) in oldBySession.sorted(by: { $0.key < $1.key }) {
            guard let lba = lbaBySession[session] else { continue }
            let items = DiscExportPlan.withoutNestedDuplicates(paths)
            if items.isEmpty { continue }
            jobs.append(DiscExportJob(session: session,
                                      startLba: lba,
                                      subdir: DiscExportPlan.oldVersionsSubdir(session: session),
                                      paths: items))
        }
        return jobs
    }
}
