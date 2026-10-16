// DiscReader.swift — 读盘：绕过 macOS「只挂第一个 session」的限制，读 multi-session 盘上任意 session
//
// 背景（AGENTS.md「项目状态」/ 坑 20）：macOS 对 write-once 盘多 session 固定挂第一个 session，
// 追刻内容在本机不可见。本文件用 xorriso（libburnia）按 session 读裸设备：
//   -toc                                  列 session
//   -load session N -find / -exec lsdl --  该 session 的完整目录树 + 属性
//   -find / -exec show_time mus --         可排序的 mtime（UTC）
//   -osirrox on -extract                   把选中项导出到本地
//
// 依赖：xorriso（brew install xorriso）。解析全部走纯函数，selftest 覆盖。

import Foundation

/// 盘上的一个 session（xorriso -toc 的 "ISO session" 行）。
public struct DiscSession: Equatable, Sendable, CustomStringConvertible {
    /// 1-based，xorriso 的 "Idx" 列
    public let index: Int
    /// 起始扇区（sbsector）
    public let startSector: Int
    /// session 占用的扇区数（toc 的 "26s" 列），未知为 nil
    public let sizeSectors: Int?
    /// 卷标（可能为空）
    public let volumeId: String?

    public init(index: Int, startSector: Int, sizeSectors: Int? = nil, volumeId: String? = nil) {
        self.index = index
        self.startSector = startSector
        self.sizeSectors = sizeSectors
        self.volumeId = volumeId
    }

    public var description: String {
        let size = sizeSectors.map { "\($0)s" } ?? "?"
        return "session \(index) @扇区\(startSector) (\(size)) \(volumeId ?? "")"
    }
}

/// 目录树里的一个节点（目录或文件）。
public struct DiscEntry: Equatable, Sendable {
    /// 盘内绝对路径，如 "/sub/b.txt"
    public let path: String
    public let isDirectory: Bool
    public let sizeBytes: Int64
    /// 可排序 UTC 时间戳 "YYYY.MM.DD.hhmmss"，缺省 nil
    public let mtimeUTC: String?

    public init(path: String, isDirectory: Bool, sizeBytes: Int64, mtimeUTC: String? = nil) {
        self.path = path
        self.isDirectory = isDirectory
        self.sizeBytes = sizeBytes
        self.mtimeUTC = mtimeUTC
    }

    /// 末段名字（根 "/" 为空串）
    public var name: String {
        (path as NSString).lastPathComponent
    }

    /// 父目录路径（根为 nil）
    public var parent: String? {
        guard path != "/" else { return nil }
        let p = (path as NSString).deletingLastPathComponent
        return p.isEmpty ? "/" : p
    }
}

public enum DiscReader {

    // MARK: - 工具定位

    public static var xorrisoPath: String? { RouteB.tool("xorriso") }

    public static var available: Bool { xorrisoPath != nil }

    // MARK: - 纯函数：命令行组装（selftest 覆盖）

    public static func tocArgs(target: String) -> [String] {
        ["-indev", target, "-toc"]
    }

    /// 一次调用同时取属性（lsdl）与 mtime（show_time mus）。
    public static func treeArgs(target: String, session: Int) -> [String] {
        ["-indev", target, "-load", "session", String(session),
         "-find", "/", "-exec", "lsdl", "--",
         "-find", "/", "-exec", "show_time", "mus", "--"]
    }

    /// -osirrox on:o_excl_off：允许覆盖已存在的同名目标文件
    public static func extractArgs(target: String, session: Int, items: [String], dest: String) -> [String] {
        var args = ["-osirrox", "on:o_excl_off", "-indev", target, "-load", "session", String(session)]
        for item in items {
            args += ["-extract", item, dest + (item.hasPrefix("/") ? item : "/" + item)]
        }
        return args
    }

    /// 缺省展示哪个 session：最新（最后一个）。
    public static func defaultSessionIndex(in sessions: [DiscSession]) -> Int? {
        sessions.last?.index
    }

    // MARK: - 纯函数：输出解析（selftest 覆盖）

    /// 解析 -toc 输出里的 "ISO session" 行：
    /// `ISO session  :   1 ,        32 ,        26s , FIXTURE`
    public static func parseTOC(_ output: String) -> [DiscSession] {
        var result: [DiscSession] = []
        for line in output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("ISO session") else { continue }
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let fields = trimmed[trimmed.index(after: colon)...]
                .split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count >= 2,
                  let index = Int(fields[0]),
                  let start = Int(fields[1]) else { continue }
            var size: Int?
            if fields.count >= 3 {
                size = Int(fields[2].replacingOccurrences(of: "s", with: ""))
            }
            var volid: String?
            if fields.count >= 4, !fields[3].isEmpty {
                volid = fields[3]
            }
            result.append(DiscSession(index: index, startSector: start, sizeSectors: size, volumeId: volid))
        }
        return result
    }

    /// 解析 -find / -exec lsdl -- 的每行（形如 `ls -dl` 输出）：
    /// `drwxr-xr-x    1 0        0               0 Oct 16 18:42 '/sub'`
    /// 返回 (path, isDirectory, sizeBytes)。
    static func parseLsdl(_ output: String) -> [(path: String, isDirectory: Bool, sizeBytes: Int64)] {
        var result: [(path: String, isDirectory: Bool, sizeBytes: Int64)] = []
        for line in output.split(separator: "\n") {
            let s = String(line)
            guard !s.isEmpty else { continue }
            let perms = s.prefix(1)
            guard perms == "d" || perms == "-" || perms == "l" else { continue }
            // 字段：perms links uid gid size Mon Day HH:MM|YYYY 'path'
            let tokens = s.split(separator: " ", omittingEmptySubsequences: true)
            guard tokens.count >= 9, let size = Int64(tokens[4]) else { continue }
            guard isLsDate(tokens[5], tokens[6], tokens[7]) else { continue }
            let path = shellUnquote(tokens[8...].joined(separator: " "))
            guard path.hasPrefix("/") else { continue }
            result.append((path, perms == "d", size))
        }
        return result
    }

    /// 解析 -find / -exec show_time mus -- 的每行：
    /// `2026.10.16.104241  '/a.txt'` → path: 时间戳
    static func parseTimes(_ output: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard parts.count == 2 else { continue }
            let stamp = String(parts[0])
            guard isSortableStamp(stamp) else { continue }
            let path = shellUnquote(String(parts[1]).trimmingCharacters(in: .whitespaces))
            guard path.hasPrefix("/") else { continue }
            result[path] = stamp
        }
        return result
    }

    /// "Oct 16 18:42" 或 "Oct 16  2025"
    private static func isLsDate(_ month: Substring, _ day: Substring, _ timeOrYear: Substring) -> Bool {
        guard month.count == 3, month.first!.isLetter, Int(day) != nil else { return false }
        return timeOrYear.contains(":") || timeOrYear.count == 4
    }

    /// "YYYY.MM.DD.hhmmss"
    static func isSortableStamp(_ s: String) -> Bool {
        guard s.count == 17 else { return false }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
    }

    /// xorriso 的 shell 风格引用：`'/it'"'"'s.txt'` → `/it's.txt`；
    /// 常规名字就是 `'name'`。单/双引号段拼接，段外字符字面保留。
    public static func shellUnquote(_ s: String) -> String {
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c == "'" || c == "\"" {
                i = s.index(after: i)
                while i < s.endIndex, s[i] != c {
                    out.append(s[i])
                    i = s.index(after: i)
                }
                if i < s.endIndex { i = s.index(after: i) }
            } else {
                out.append(c)
                i = s.index(after: i)
            }
        }
        return out
    }

    /// 合并 lsdl 与 show_time 的输出 → 目录树节点（根在前，随后按路径排序）。
    public static func mergeEntries(lsdlOutput: String, timesOutput: String) -> [DiscEntry] {
        let times = parseTimes(timesOutput)
        var entries = parseLsdl(lsdlOutput).map {
            DiscEntry(path: $0.path, isDirectory: $0.isDirectory, sizeBytes: $0.sizeBytes, mtimeUTC: times[$0.path])
        }
        entries.sort { a, b in
            if a.path == "/" { return b.path != "/" }
            if b.path == "/" { return false }
            return a.path < b.path
        }
        return entries
    }

    // MARK: - 执行

    /// 解析目标：nil → 引擎发现的第一个光驱；已存在的路径（fixture 镜像）原样使用；
    /// "disk4" → /dev/disk4（退回 /dev/rdisk4）。
    /// 开发钩子：环境变量 CASTBURN_INDEV 可把 nil 目标指向 fixture 镜像（GUI 无光驱调试用）。
    public static func resolveTarget(bsdName: String?) throws -> String {
        if let raw = bsdName {
            if FileManager.default.fileExists(atPath: raw) { return raw }
            if raw.hasPrefix("/") { return raw }
            let fm = FileManager.default
            let candidates = ["/dev/\(raw)", "/dev/r\(raw)"]
            if let hit = candidates.first(where: { fm.fileExists(atPath: $0) }) { return hit }
            return "/dev/\(raw)"
        }
        if let env = ProcessInfo.processInfo.environment["CASTBURN_INDEV"], !env.isEmpty {
            return env
        }
        guard let device = DiscProbe.device(bsdName: nil), let bsd = device.bsdName() else {
            throw EngineError.noWritableDevice
        }
        return try resolveTarget(bsdName: bsd)
    }

    public static func sessions(target: String) throws -> [DiscSession] {
        let r = try run(tocArgs(target: target))
        guard r.status == 0 else {
            throw EngineError.discReadFailed(RouteB.tail(r.output))
        }
        return parseTOC(r.output)
    }

    public static func entries(target: String, session: Int) throws -> [DiscEntry] {
        let r = try run(treeArgs(target: target, session: session))
        guard r.status == 0 else {
            throw EngineError.discReadFailed(RouteB.tail(r.output))
        }
        let entries = mergeEntries(lsdlOutput: r.output, timesOutput: r.output)
        guard !entries.isEmpty else {
            throw EngineError.discReadFailed("xorriso 未列出任何节点（session \(session) 可能不存在）")
        }
        return entries
    }

    /// 导出选中项（盘内路径 → dest 下同构路径）。
    public static func extract(target: String, session: Int, items: [String], to dest: String) throws {
        guard !items.isEmpty else { return }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: dest, isDirectory: &isDir) {
            guard isDir.boolValue else { throw EngineError.discReadFailed("导出目标是文件，不是目录: \(dest)") }
        } else {
            try FileManager.default.createDirectory(atPath: dest, withIntermediateDirectories: true)
        }
        let r = try run(extractArgs(target: target, session: session, items: items, dest: dest))
        guard r.status == 0 else {
            throw EngineError.discReadFailed(RouteB.tail(r.output))
        }
    }

    // MARK: - 挂载状态（GUI 读盘前提示用）

    /// 该设备当前挂载的卷（如 ["/Volumes/CASTBURN"]）。BSD 名不带 disk 前缀也可。
    public static func mountedVolumes(bsdName: String) -> [String] {
        let short = bsdName.replacingOccurrences(of: "/dev/", with: "")
        let r = try? run(exe: "/sbin/mount", args: [])
        guard let out = r?.output else { return [] }
        var result: [String] = []
        for line in out.split(separator: "\n") {
            // 形如 "/dev/disk4s0 on /Volumes/CASTBURN (udf, ...)"
            guard line.hasPrefix("/dev/\(short)s") else { continue }
            guard let onRange = line.range(of: " on ") else { continue }
            let rest = line[onRange.upperBound...]
            let mountPoint = rest.split(separator: " ").first.map(String.init) ?? ""
            if !mountPoint.isEmpty { result.append(mountPoint) }
        }
        return result
    }

    /// 解挂整个设备（GUI 的「按钮直接解挂」，同 坑 15 的 waiti 前置操作）。
    public static func unmountDisk(bsdName: String) throws {
        let node = bsdName.hasPrefix("/dev/") ? bsdName : "/dev/\(bsdName)"
        let r = try run(exe: "/usr/sbin/diskutil", args: ["unmountDisk", node])
        guard r.status == 0 else {
            throw EngineError.discReadFailed(RouteB.tail(r.output))
        }
    }

    // MARK: - 子进程

    static func run(_ args: [String]) throws -> RouteB.RunResult {
        guard let exe = xorrisoPath else { throw EngineError.xorrisoMissing }
        return try run(exe: exe, args: args)
    }

    static func run(exe: String, args: [String]) throws -> RouteB.RunResult {
        try RouteB.capture(exe, args)
    }
}
