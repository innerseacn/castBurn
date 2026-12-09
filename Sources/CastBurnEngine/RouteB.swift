// RouteB.swift — 路线 B：外部 cdrtools（mkisofs + cdrecord）写 multi-session 盘
//
// 为什么需要它（AGENTS.md「项目状态」）：
//   CDBOW 对 DVD 只有 DAO 一种策略、写完就封盘 → 框架无法追刻；
//   cdrecord `-multi` 首写后盘保持 `appendable`，追刻加 `-force`，写完必须 `-fix`（2026-09-30 真机实测）。
// 已知限制（E-C / E-D 实测）：macOS 挂载时只给第一个 session 的文件，后续 session 在本机不可见。
//
// 安全红线（AGENTS.md 坑 24/26）：**绝不中途杀进程**——半途 kill mkisofs/cdrecord 会让光驱留下
// 永不返回的 SCSI 命令，设备卡死且盘报废。因此 abort() 是空实现。

import Foundation

public enum RouteB {

    public static let volumeLabel = "CASTBURN"

    // MARK: - 工具链定位（GUI 可能由 Finder 启动，PATH 极简 → 查固定目录）

    public static let toolDirs = ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", "/usr/bin", "/bin"]

    private static let cacheLock = NSLock()
    private static var toolCache: [String: String?] = [:]

    /// 找可执行文件：先查固定目录，再退回当前进程 PATH（终端 `swift run` 时 PATH 更全）。
    public static func tool(_ name: String) -> String? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let hit = toolCache[name] { return hit }
        let exe = FileManager.default.isExecutableFile(atPath:)
        var found: String?
        for dir in toolDirs {
            let p = "\(dir)/\(name)"
            if exe(p) { found = p; break }
        }
        if found == nil {
            let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
            for dir in path.split(separator: ":") {
                let p = "\(dir)/\(name)"
                if exe(p) { found = p; break }
            }
        }
        toolCache[name] = found
        return found
    }

    public static var toolsAvailable: Bool {
        tool("mkisofs") != nil && tool("cdrecord") != nil
    }

    // MARK: - 纯函数：命令行组装（selftest 覆盖）

    /// mkisofs 参数。ISO9660 + Joliet + RockRidge：
    /// - `-J`：Joliet 目录（UCS-2 文件名）——macOS/Windows 原生支持，中文文件名不乱码
    ///   （2026-12-09 实测：`-udf` 会写 UTF-8 字节但 PVD 声明 Latin-1，macOS 挂载必乱码；
    ///   与 CDBOW 路线实际写出的 ISO9660+Joliet 一致）
    /// - Parameter nextSessionStart: 追刻时下一 session 的起始扇区（框架的 invisible track start）；首写为 nil。
    public static func imageArgs(files: [String], output: String, nextSessionStart: Int?) -> [String] {
        var args = ["-J", "-r", "-V", volumeLabel]
        if let next = nextSessionStart {
            args += ["-C", "0,\(next)"]
        }
        args += ["-o", output]
        args += files
        return args
    }

    /// cdrecord 写入参数。
    /// - `dev=`：**必给**——macOS 的 schily 工具没有 bus scan，缺省去试 IOBDServices/15 必失败
    ///   （2026-10-17 实测），地址由 `DiscImage.address` 派生
    /// - `-waiti`：先阻塞等 stdin，让「解挂 → 打开 SCSI」顺序可控（坑 15）
    /// - `-multi`：首写保持盘 open（路线 B 的核心能力）
    /// - `-force`：追刻时跳过 drv_dvd.c 已知的 rzone size 归零 bug（坑 17）
    public static func burnArgs(device: String, image: String, append: Bool) -> [String] {
        var args = ["dev=\(device)", "-waiti", "-multi"]
        if append { args += ["-force"] }
        args += ["-data", image]
        return args
    }

    /// 追刻后固化 session 结构；首写由 cdrecord 自动 fixate，无需显式 -fix（坑 18）。
    public static func fixArgs(device: String, append: Bool) -> [String]? {
        append ? ["dev=\(device)", "-waiti", "-force", "-fix"] : nil
    }

    /// GUI「自动」引擎选择：可追刻的盘 / 空白 DVD 用路线 B（框架会把 DVD 封死，之后无法追刻）。
    public static func shouldAutoUse(kind: DiscStatus.Kind, mediaType: String?, toolsAvailable: Bool) -> Bool {
        guard toolsAvailable else { return false }
        switch kind {
        case .appendable:
            return true
        case .blank:
            return mediaType?.uppercased().hasPrefix("DVD") == true
        default:
            return false
        }
    }

    // MARK: - 追刻参数来源

    /// 下一 session 起始扇区：优先取 CDBOW 报告的 invisible track（免去 cdrecord -msinfo 的独占竞态）。
    public static func nextSessionStart(bsdName: String?) -> Int? {
        guard let device = DiscProbe.device(bsdName: bsdName) else { return nil }
        let tracks = DiscProbe.trackInfos(of: device)
        guard let invisible = tracks.first(where: { $0.trackType.lowercased().contains("invisible") }),
              let raw = invisible.startAddress else { return nil }
        return Int(raw)
    }

    // MARK: - 启动

    /// 用路线 B 写（追刻）一个 session。
    ///
    /// 返回即开始后台执行；用 `poll()` / `progress` 观察。
    /// `displayName` 用于派生 `dev=` 地址（多光驱时按 INQUIRY 名匹配）。
    public static func start(files: [URL], bsdName: String?, displayName: String? = nil,
                             status: DiscStatus) throws -> RouteBOperation {
        guard !files.isEmpty else { throw EngineError.mediaBlank(filesToWrite: 0) }
        guard let mkisofs = tool("mkisofs"), let cdrecord = tool("cdrecord") else {
            throw EngineError.routeBToolsMissing
        }
        let append = status.kind == .appendable
        var next: Int?
        if append {
            guard let start = nextSessionStart(bsdName: bsdName) else {
                throw EngineError.nextSessionUnknown
            }
            next = start
        }
        let deviceAddress = try DiscImage.address(forDisplayName: displayName, bsdName: bsdName)
        let log = BurnLog()
        log.log("burn start (cdrecord)")
        log.log("bsd=\(bsdName ?? "-") dev=\(deviceAddress) append=\(append) nextSessionStart=\(next.map { String($0) } ?? "-")")
        log.log("files: \(files.map { $0.path }.joined(separator: " "))")
        return RouteBOperation(files: files,
                               bsdName: bsdName,
                               deviceAddress: deviceAddress,
                               append: append,
                               nextSessionStart: next,
                               mkisofs: mkisofs,
                               cdrecord: cdrecord,
                               log: log)
    }

    // MARK: - 子进程执行（不做任何超时杀进程）

    public struct RunResult {
        public let status: Int32
        public let output: String
    }

    /// 普通捕获式运行（mkisofs 用）。
    static func capture(_ exe: String, _ args: [String]) throws -> RunResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return RunResult(status: p.terminationStatus,
                         output: String(data: data, encoding: .utf8) ?? "")
    }

    /// `-waiti` 竞态处理：起进程 → 解挂 → 喂 stdin → cdrecord 才打开 SCSI（坑 15 的实测可行解）。
    static func waitiRun(_ exe: String, _ args: [String], unmountNode: String?) throws -> RunResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let stdin = Pipe()
        let out = Pipe()
        p.standardInput = stdin
        p.standardOutput = out
        p.standardError = out
        try p.run()
        // 等 cdrecord 解析完参数、阻塞在 -waiti 上（实测 ~1s 内必到）
        Thread.sleep(forTimeInterval: 1.0)
        if let node = unmountNode {
            unmountDisk(node)
        }
        Thread.sleep(forTimeInterval: 0.1)
        try? stdin.fileHandleForWriting.write(contentsOf: Data("x".utf8))
        try? stdin.fileHandleForWriting.close()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return RunResult(status: p.terminationStatus,
                         output: String(data: data, encoding: .utf8) ?? "")
    }

    private static func unmountDisk(_ node: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        p.arguments = ["unmountDisk", node]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }

    /// 失败时给人看的输出尾部。
    static func tail(_ s: String, maxLines: Int = 20) -> String {
        let lines = s.split(separator: "\n", omittingEmptySubsequences: true)
        return lines.suffix(maxLines).joined(separator: "\n")
    }
}

// MARK: - 路线 B 操作句柄

/// `BurnRunning` 的 cdrecord 适配器（与 CDBOW 适配器 `BurnOperation` 并列；GUI 只认接缝）。
///
/// 进度：cdrecord 在管道输出下不吐百分比 → percent 固定 -1（GUI 按 0 显示，同 GT33N 行为）。
public final class RouteBOperation: BurnRunning {

    private let lock = NSLock()
    private var _progress = BurnProgress(state: .preparing, percent: -1)
    private var _log = ""

    private let files: [URL]
    private let bsdName: String?
    private let deviceAddress: String
    private let append: Bool
    private let nextSessionStart: Int?
    private let mkisofs: String
    private let cdrecord: String
    private let fileLog: BurnLog

    public var progress: BurnProgress {
        lock.lock()
        defer { lock.unlock() }
        return _progress
    }


    init(files: [URL], bsdName: String?, deviceAddress: String, append: Bool, nextSessionStart: Int?,
         mkisofs: String, cdrecord: String, log: BurnLog) {
        self.files = files
        self.bsdName = bsdName
        self.deviceAddress = deviceAddress
        self.append = append
        self.nextSessionStart = nextSessionStart
        self.mkisofs = mkisofs
        self.cdrecord = cdrecord
        self.fileLog = log
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.perform()
        }
    }

    /// 路线 B 的状态由后台线程直接更新，这里无需做任何事（保持与 BurnOperation 同形）。
    public func poll() {}

    public func statusSummary() -> String {
        lock.lock()
        let l = _log
        lock.unlock()
        if let p = fileLog.fileURL {
            return l + "完整日志: \(p.path)\n"
        }
        return l
    }

    /// 本次烧录的日志文件路径（nil = 日志未启用）
    public var logFileURL: URL? { fileLog.fileURL }

    /// 空实现——**刻录过程中绝不中断**（中断会卡死光驱并可能报废盘，见 AGENTS 坑 24/26）。
    public func abort() {}

    // MARK: - 后台执行

    private func set(_ state: BurnProgress.State) {
        lock.lock()
        _progress = BurnProgress(state: state, percent: -1)
        lock.unlock()
    }

    private func log(_ text: String) {
        lock.lock()
        _log += text
        lock.unlock()
        fileLog.log(text)
    }

    private func finish(_ state: BurnProgress.State) {
        lock.lock()
        _progress = BurnProgress(state: state,
                                           percent: state == .done ? 100 : -1)
        lock.unlock()
    }

    private func perform() {
        let fm = FileManager.default
        let iso = fm.temporaryDirectory
            .appendingPathComponent("castburn-\(UUID().uuidString).iso")
        defer { try? fm.removeItem(at: iso) }
        let node = bsdName.flatMap { DiscNode(rawName: $0) }?.blockNode

        do {
            set(.preparing)
            let imgArgs = RouteB.imageArgs(files: files.map { $0.path },
                                           output: iso.path,
                                           nextSessionStart: append ? nextSessionStart : nil)
            log("$ mkisofs \(imgArgs.joined(separator: " "))\n")
            let img = try RouteB.capture(mkisofs, imgArgs)
            log(img.output)
            guard img.status == 0 else {
                throw EngineError.burnFailed("mkisofs 失败\n" + RouteB.tail(img.output))
            }

            set(.burning)
            let burnArgs = RouteB.burnArgs(device: deviceAddress, image: iso.path, append: append)
            log("$ cdrecord \(burnArgs.joined(separator: " "))\n")
            let burn = try RouteB.waitiRun(cdrecord, burnArgs, unmountNode: node)
            log(burn.output)
            guard burn.status == 0 else {
                throw EngineError.burnFailed("cdrecord 写入失败\n" + RouteB.tail(burn.output))
            }

            if let fixArgs = RouteB.fixArgs(device: deviceAddress, append: append) {
                log("$ cdrecord \(fixArgs.joined(separator: " "))\n")
                let fix = try RouteB.waitiRun(cdrecord, fixArgs, unmountNode: node)
                log(fix.output)
                guard fix.status == 0 else {
                    throw EngineError.burnFailed("cdrecord 固化 session 失败\n" + RouteB.tail(fix.output))
                }
            }

            finish(.done)
            log("result: done\n")
            fileLog.close()
        } catch {
            let msg = UserText.text(for: error)
            log(msg + "\n")
            finish(.failed(msg))
            log("result: failed\n")
            fileLog.close()
        }
    }
}
