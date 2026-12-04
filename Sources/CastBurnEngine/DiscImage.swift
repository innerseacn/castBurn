// DiscImage.swift — 设备盘 → 临时镜像：读真盘的传输层
//
// 为什么需要这一层（2026-10-17 实测）：
//  1. Homebrew 的 xorriso 在 macOS 是 sg-dummy 编译（libburn 没有 Darwin MMC 后端）：
//     `xorriso -devices` 报 "No MMC transport adapter is present"，
//     任何 /dev/diskN 目标都被 `not MMC and -drive_class 'caution' '/dev'` 拒绝。
//     xorriso 在本机只能读**镜像文件**（stdio: 伪设备）。
//  2. /dev/diskN 是 root:operator 640，普通用户连 dd 都读不了（实测 Permission denied），
//     所以也不能用 `stdio:/dev/diskN` 绕过。
//  3. cdrtools 的 readcd 走 IOKit（SCSITaskDeviceInterface），**用户权限即可**：
//     把盘上已用区域 dump 成镜像文件，之后所有 session/目录/导出操作复用 xorriso 镜像管线
//     （fixture 上已全绿的代码路径）。
//
// 地址：schily 工具在 macOS 用 `dev=IODVDServices/N`（N 是同类服务枚举序号，单光驱即 0；
// 多光驱时用 `cdrecord -inq` 的 INQUIRY 文本按显示名匹配）。探测结果进程内缓存。

import Foundation

public enum DiscImage {

    // MARK: - 纯函数（selftest 覆盖）

    /// readcd 的 `sectors=` 是 [start, end) 半开区间（readcd -help：`sectors=0-1` 读 1 个扇区）。
    public static func sectorsArg(start: Int64 = 0, endExclusive: Int64) -> String {
        "sectors=\(start)-\(endExclusive)"
    }

    /// readcd 参数：`f=` 输出镜像，`retries=8` 防坏区无限重试（默认 128）。
    public static func readcdArgs(devAddress: String, image: String, endExclusive: Int64) -> [String] {
        ["dev=\(devAddress)", "f=\(image)", sectorsArg(endExclusive: endExclusive), "retries=8"]
    }

    /// 按 track 划分的读盘区间（半开 [start, end)，2048B 扇区单位）。
    /// **第一个 track**（start=0）的 CDBOW 长度可能是假值（open track 固定报 65264，2026-12-04 实测）
    /// → 用驱动器自报末端（capacityEnd）钳制；**后续 track** 超出驱动器自报容量（open 盘只报首个
    /// session，readcd 按容量钳区间会直接 0 字节，2026-12-04 实测）→ 直接用 CDBOW 值。
    /// 空 track（预留未写）跳过。
    public static func blockRanges(tracks: [TrackInfo], capacityEnd: Int64?) -> [(start: Int64, end: Int64)] {
        var result: [(start: Int64, end: Int64)] = []
        let sorted = tracks.sorted { a, b in
            (Int64(a.startAddress ?? "")) ?? 0 < (Int64(b.startAddress ?? "")) ?? 0
        }
        for t in sorted {
            guard !t.isEmpty,
                  let start = Int64(t.startAddress ?? ""),
                  let len = t.lengthSectors, len > 0 else { continue }
            let end = start == 0 ? effectiveEndSector(cdbow: start + len, drive: capacityEnd) : start + len
            if end > start { result.append((start, end)) }
        }
        return result
    }


    /// readcd 输出行里的整数字段：以 `key` 开头的行中、`unit` 之前的整数
    /// （如 `Capacity: 320 Blocks`、`Sectorsize: 2048 Bytes`）。找不到 → nil。
    public static func intField(_ key: String, unit: String, in output: String) -> Int64? {
        for raw in output.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix(key) else { continue }
            let rest = line.dropFirst(key.count)
            guard let unitRange = rest.range(of: unit)?.lowerBound else { continue }
            let num = rest[..<unitRange].trimmingCharacters(in: .whitespaces)
            if let v = Int64(num) { return v }
        }
        return nil
    }

    /// 驱动器自报的已用末端（endExclusive，2048B 扇区单位）。
    /// **open（未关闭）盘**：readcd 报的是 open session 最后有效扇区 = 数据末端真值；
    /// 已关闭盘：报整盘容量（恒 ≥ 数据末端，取 min 无副作用）。
    public static func capacityEndSector(_ output: String) -> Int64? {
        guard let blocks = intField("Capacity:", unit: "Blocks", in: output),
              let size = intField("Sectorsize:", unit: "Bytes", in: output), size > 0 else { return nil }
        return blocks * size / 2048
    }

    /// dump 上界：CDBOW 末端与驱动器自报末端取较小者。
    /// CDBOW 对 **incomplete track** 的 length 可能是假值（2026-12-04 实测：报 65264，
    /// 驱动器实际只有 320）——按假值 dump 时 readcd 钳到自报容量后退出码 0 → 误报「读取不完整」。
    public static func effectiveEndSector(cdbow: Int64, drive: Int64?) -> Int64 {
        guard let drive else { return cdbow }
        return min(cdbow, drive)
    }

    /// 用最小 readcd（1 扇区）探测驱动器自报末端；失败且盘挂着 → 解挂重试一次（坑 15/32 同源竞态）；
    /// 仍失败 → nil（调用方退回 CDBOW 值，dump 内有事后兜底）。
    public static func driveCapacityEnd(devAddress: String, bsdName: String) -> Int64? {
        guard let readcd = RouteB.tool("readcd") else { return nil }
        let fm = FileManager.default
        let dir = cacheDirectory()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let probe = dir.appendingPathComponent("capacity-probe.img")
        defer { try? fm.removeItem(at: probe) }
        let args = readcdArgs(devAddress: devAddress, image: probe.path, endExclusive: 1)
        for attempt in 1...2 {
            guard let r = try? runCaptured(readcd, args), r.status == 0 else {
                if attempt == 1, !DiscReader.mountedVolumes(bsdName: bsdName).isEmpty {
                    try? DiscReader.unmountDisk(bsdName: bsdName)
                    continue
                }
                return nil
            }
            return capacityEndSector(r.output)
        }
        return nil
    }
    /// INQUIRY 输出与 CDBOW 显示名匹配：显示名按空白拆词，去掉词内非字母数字后
    /// 要求**每个词**都出现在归一化后的 INQUIRY 文本里（INQUIRY 的 vendor 与 product 是两段，
    /// 直接整串子串匹配会漏，如 'HL-DT-ST' + 'DVDRAM GT33N'）。
    public static func inquiryMatches(displayName: String, inquiry: String) -> Bool {
        func norm(_ s: String) -> String {
            s.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        let haystack = norm(inquiry)
        let tokens = displayName.split(whereSeparator: { $0.isWhitespace })
            .map { norm(String($0)) }
            .filter { !$0.isEmpty }
        return !tokens.isEmpty && tokens.allSatisfy { haystack.contains($0) }
    }

    /// 缓存文件名：盘是只读介质，track 布局不变 ⇒ 内容不变（新追刻必然改变布局）。
    /// 区间按 CDBOW track 起点/末端拼入名字（`0-320+93952-94384`），任何 track 变化都换名。
    public static func cacheFileName(bsdName: String, ranges: [(start: Int64, end: Int64)]) -> String {
        let short = bsdName.replacingOccurrences(of: "/dev/", with: "")
        let spec = ranges.map { "\($0.start)-\($0.end)" }.joined(separator: "+")
        return "disc-\(short)-\(spec).img"
    }

    /// 临时镜像目录：~/Library/Caches/dev.castburn/
    public static func cacheDirectory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("dev.castburn", isDirectory: true)
    }

    // MARK: - scg 设备地址（dev=IODVDServices/N）

    /// macOS 上 schily 工具的驱动器服务类（按驱动能力分家）。
    static let scgClasses = ["IODVDServices", "IOCompactDiscServices", "IOBDServices"]

    private static var addressCache: [String: String] = [:]

    /// 派生 `dev=IODVDServices/N`。
    /// 探测用 `cdrecord -inq`（设备级 INQUIRY，无盘也能答）：显示名命中即返回；
    /// 否则收集全部候选，单光驱取唯一可用项，多光驱无法唯一确定时报错列候选。
    public static func address(forDisplayName displayName: String?, bsdName: String? = nil) throws -> String {
        let key = (displayName ?? "") + "|" + (bsdName ?? "")
        if let hit = addressCache[key] { return hit }

        guard let cdrecord = RouteB.tool("cdrecord") else {
            throw EngineError.discReadFailed("未找到 cdrecord（cdrtools 套件，请 brew install cdrtools）")
        }
        let wantName = (displayName?.isEmpty == false)
        var candidates: [String] = []
        for cls in scgClasses {
            for unit in 0..<8 {
                let address = "\(cls)/\(unit)"
                guard let r = try? runCaptured(cdrecord, ["dev=\(address)", "-inq"]), r.status == 0 else {
                    continue
                }
                if wantName, let name = displayName, inquiryMatches(displayName: name, inquiry: r.output) {
                    addressCache[key] = address
                    return address
                }
                if !wantName {
                    addressCache[key] = address
                    return address
                }
                candidates.append(address)
            }
        }
        if candidates.count == 1 {
            addressCache[key] = candidates[0]
            return candidates[0]
        }
        guard candidates.isEmpty else {
            let list = candidates.joined(separator: "、")
            throw EngineError.discReadFailed(
                "找到多个光驱（\(list)）但都无法与当前设备名匹配（\(displayName ?? "无名字")）")
        }
        throw EngineError.discReadFailed("找不到可用的 SCSI 设备地址（cdrecord -inq 探测全失败）——光驱是否已连接？")
    }

    // MARK: - dump

    public struct DumpResult {
        public let imagePath: String
        public let bytes: Int64
        public let fromCache: Bool
    }

    /// 把盘上各 track 的数据 dump 成临时镜像（有缓存直接复用）。
    /// 读法（2026-12-04 实测定案）：**直读 /dev/rdiskN 块设备**（owner 权限即可，
    /// 挂载态可读、无需 SCSI 独占、无需解挂），按 track 分段、间隙零填充拼装——
    /// readcd 被驱动器自报容量钳死（open 盘只报首 session，后续 session 区间直接 0 字节），
    /// 且 rzone 预留区 EIO 会卡死整段读，按 track 分段是唯一可行路径。
    /// - Parameter progress: 0…1，按已读扇区进度。
    public static func dump(bsdName: String,
                            tracks: [TrackInfo],
                            capacityEnd: Int64?,
                            progress: ((Double) -> Void)? = nil) throws -> DumpResult {
        let ranges = blockRanges(tracks: tracks, capacityEnd: capacityEnd)
        guard !ranges.isEmpty else {
            throw EngineError.discReadFailed("读不出盘上已写长度（\(bsdName) 的报告里没有有效 track）")
        }
        let fm = FileManager.default
        let dir = cacheDirectory()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let total = ranges.map { $0.end }.max() ?? 0
        let needed = total * 2048
        let final = dir.appendingPathComponent(cacheFileName(bsdName: bsdName, ranges: ranges))
        if let size = (try? fm.attributesOfItem(atPath: final.path))?[.size] as? Int64, size == needed {
            progress?(1)
            return DumpResult(imagePath: final.path, bytes: needed, fromCache: true)
        }
        try? fm.removeItem(at: final)

        guard let free = (try? fm.attributesOfFileSystem(forPath: dir.path))?[.systemFreeSize] as? Int64 else {
            throw EngineError.discReadFailed("无法读取缓存目录磁盘空间: \(dir.path)")
        }
        let margin: Int64 = 256 * 1024 * 1024
        guard free > needed + margin else {
            throw EngineError.discReadFailed(
                "磁盘空间不足：临时镜像需要 \(byteText(needed))，可用 \(byteText(free))。"
                + "可清理 \(dir.path)")
        }

        let rawPath = "/dev/rdisk" + bsdName.replacingOccurrences(of: "/dev/", with: "").replacingOccurrences(of: "disk", with: "")
        var chunks: [(start: Int64, data: Data)] = []
        var read = Int64(0)
        for r in ranges {
            let span = r.end - r.start
            let r2 = try blockRead(path: rawPath, start: r.start, end: r.end) { p in
                let done = read + Int64(p * Double(span))
                progress?(Double(done) / Double(total))
            }
            let data = r2.data
            let actualEnd = r2.actualEnd
            guard actualEnd > r.start else {
                throw EngineError.discReadFailed("读不出扇区 \(r.start) 起的数据（track 无内容或读权限不足）")
            }
            chunks.append((r.start, data))
            read += span
        }

        let partial = dir.appendingPathComponent(final.lastPathComponent + ".partial")
        try? fm.removeItem(at: partial)
        try assembleImage(chunks: chunks, totalSectors: total, dest: partial)
        try fm.moveItem(at: partial, to: final)
        progress?(1)
        return DumpResult(imagePath: final.path, bytes: needed, fromCache: false)
    }

    /// 直读块设备扇区区间 [start, end)：逐块读，遇到 EIO（未写预留区 / 写截断末端）即停，
    /// 返回实际读到的末端。未写区的 EIO 会被内核 SCSI 重试卡数分钟 → 每块带超时（60s），
    /// 超时按边界处理放弃该块（后台线程滞留到内核超时自行结束，fd 不关避免复用竞态）。
    /// 立即 EIO（重插后驱动未就绪，2026-12-04 实测）重试 2 次。
    public static func blockRead(path: String, start: Int64, end: Int64,
                                 chunkSectors: Int64 = 256,
                                 chunkTimeout: TimeInterval = 60,
                                 progress: ((Double) -> Void)? = nil) throws -> (data: Data, actualEnd: Int64) {
        // 设备节点可能正被重新枚举（cdrecord/readcd 的 SCSI 访问会触发，2026-12-04 实测）→ ENOENT 重试
        var fd: Int32 = -1
        for _ in 1...10 {
            fd = open(path, O_RDONLY)
            if fd >= 0 || errno != ENOENT { break }
            usleep(300_000)
        }
        guard fd >= 0 else {
            throw EngineError.discReadFailed("无法打开 \(path): \(String(cString: strerror(errno)))")
        }
        var data = Data()
        var pos = start
        while pos < end {
            let count = Int(min(chunkSectors, end - pos)) * 2048
            var chunk: Data?
            var boundary = false
            for attempt in 1...3 {
                switch timedRead(fd: fd, offset: pos, count: count, timeout: chunkTimeout) {
                case .data(let d):
                    chunk = d
                case .failed:
                    if attempt == 3 { boundary = true } else { usleep(500_000) }
                case .timedOut:
                    boundary = true
                }
                if chunk != nil || boundary { break }
            }
            guard let c = chunk else { break }
            data.append(c)
            pos += Int64(c.count) / 2048
            progress?(Double(pos - start) / Double(end - start))
        }
        return (data, pos)
    }

    private enum ReadOutcome {
        case data(Data)
        case failed    // 立即 EIO（可能瞬态）
        case timedOut  // 卡在内核 SCSI 重试（按边界处理，不重试）
    }

    private static func timedRead(fd: Int32, offset: Int64, count: Int, timeout: TimeInterval) -> ReadOutcome {
        let sem = DispatchSemaphore(value: 0)
        var result: ReadOutcome = .failed
        DispatchQueue.global(qos: .userInitiated).async {
            var buf = [UInt8](repeating: 0, count: count)
            let lba = lseek(fd, off_t(offset * 2048), SEEK_SET)
            guard lba != -1 else { sem.signal(); return }
            var total = 0
            buf.withUnsafeMutableBufferPointer { ptr in
                let base = ptr.baseAddress!
                while total < count {
                    let n = read(fd, base.advanced(by: total), count - total)
                    if n <= 0 { break }
                    total += n
                }
            }
            result = total > 0 ? .data(Data(bytes: buf, count: total)) : .failed
            sem.signal()
        }
        if sem.wait(timeout: .now() + timeout) == .timedOut { return .timedOut }
        return result
    }

    /// 把各 track 数据块拼成完整布局镜像（间隙零填充，APFS 稀疏文件不占盘）。
    public static func assembleImage(chunks: [(start: Int64, data: Data)], totalSectors: Int64, dest: URL) throws {
        try? FileManager.default.removeItem(at: dest)
        FileManager.default.createFile(atPath: dest.path, contents: Data())
        let fh = try FileHandle(forWritingTo: dest)
        try fh.truncate(atOffset: UInt64(totalSectors) * 2048)
        for c in chunks {
            fh.seek(toFileOffset: UInt64(c.start) * 2048)
            fh.write(c.data)
        }
        fh.closeFile()
    }

    // MARK: - 进程辅助

    private static func byteText(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    public static func runCaptured(_ exe: String, _ args: [String]) throws -> RouteB.RunResult {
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
        return RouteB.RunResult(status: p.terminationStatus,
                                output: String(data: data, encoding: .utf8) ?? "")
    }

    /// 跑 readcd 并按输出文件大小回调进度；stdout/stderr 落盘（防管道满导致子进程阻塞）。
    /// 返回退出码。
    static func runPolling(_ exe: String,
                           _ args: [String],
                           imagePath: String,
                           neededBytes: Int64,
                           logURL: URL,
                           progress: ((Double) -> Void)?) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        let logHandle = try FileHandle(forWritingTo: logURL)
        p.standardOutput = logHandle
        p.standardError = logHandle
        try p.run()
        while p.isRunning {
            Thread.sleep(forTimeInterval: 0.4)
            if neededBytes > 0,
               let size = ((try? FileManager.default.attributesOfItem(atPath: imagePath))?[.size] as? Int64) {
                progress?(min(1.0, Double(size) / Double(neededBytes)))
            }
        }
        p.waitUntilExit()
        try? logHandle.close()
        return p.terminationStatus
    }
}
