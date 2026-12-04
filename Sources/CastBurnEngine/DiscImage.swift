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

    /// 已用长度的上界（起点 0 的 endExclusive）：所有**非空** track 的 max(start + length)。
    /// 空 track（`isEmpty`，预留未写）的 length 是「剩余可写容量」，必须跳过，
    /// 否则 end 会算出整盘容量 → readcd 读到盘尾失败「读取不完整」（2026-10-19 实测）。
    /// track 信息不完整（全 0）→ nil，调用方报「读不出已用长度」而不是盲 dump 整盘。
    public static func usedEndSector(tracks: [TrackInfo]) -> Int64? {
        var end: Int64 = 0
        for t in tracks {
            guard !t.isEmpty else { continue }
            guard let startText = t.startAddress,
                  let start = Int64(startText),
                  let len = t.lengthSectors else { continue }
            end = max(end, start + len)
        }
        return end > 0 ? end : nil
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

    /// 缓存文件名：盘是只读介质，已用长度不变 ⇒ 内容不变（新追刻必然改变上界）。
    public static func cacheFileName(bsdName: String, endExclusive: Int64) -> String {
        let short = bsdName.replacingOccurrences(of: "/dev/", with: "")
        return "disc-\(short)-\(endExclusive).img"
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

    /// 把盘上已用区域 dump 成临时镜像（有缓存直接复用）。
    /// - Parameter progress: 0…1，按临时文件大小轮询（readcd 不吐稳定百分比）。
    public static func dump(devAddress: String,
                            bsdName: String,
                            endExclusive: Int64,
                            progress: ((Double) -> Void)? = nil) throws -> DumpResult {
        guard let readcd = RouteB.tool("readcd") else {
            throw EngineError.discReadFailed("未找到 readcd（cdrtools 套件，请 brew install cdrtools）")
        }
        let fm = FileManager.default
        let dir = cacheDirectory()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let needed = endExclusive * 2048
        let final = dir.appendingPathComponent(cacheFileName(bsdName: bsdName, endExclusive: endExclusive))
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

        let partial = dir.appendingPathComponent(final.lastPathComponent + ".partial")
        let logURL = dir.appendingPathComponent("readcd.log")
        var attempt = 0
        while true {
            attempt += 1
            try? fm.removeItem(at: partial)
            fm.createFile(atPath: partial.path, contents: nil)
            fm.createFile(atPath: logURL.path, contents: nil)

            let status = try runPolling(readcd,
                                        readcdArgs(devAddress: devAddress, image: partial.path, endExclusive: endExclusive),
                                        imagePath: partial.path,
                                        neededBytes: needed,
                                        logURL: logURL,
                                        progress: progress)
            if status == 0 { break }

            // 首次失败且盘还挂着 → 解挂重试一次（挂载/diskarbitration 可能占着驱动器）
            if attempt == 1, !DiscReader.mountedVolumes(bsdName: bsdName).isEmpty {
                try? DiscReader.unmountDisk(bsdName: bsdName)
                continue
            }
            let tail = ((try? String(contentsOf: logURL, encoding: .utf8)) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw EngineError.discReadFailed(
                "读取光盘失败（readcd 退出码 \(status)）" + (tail.isEmpty ? "" : "\n" + RouteB.tail(tail)))
        }

        let size = ((try? fm.attributesOfItem(atPath: partial.path))?[.size] as? Int64) ?? 0
        // readcd 钳到驱动器自报容量后退出码 0：若 size 恰等于驱动器自报末端 → 视为完整镜像
        // （dump 前探测失败时的事后兜底，见 effectiveEndSector 注释）。
        let log = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        let effective = effectiveEndSector(cdbow: endExclusive, drive: capacityEndSector(log))
        guard size == effective * 2048 else {
            throw EngineError.discReadFailed("读取不完整：得到 \(byteText(size))，应为 \(byteText(effective * 2048))")
        }
        let finalPath = dir.appendingPathComponent(cacheFileName(bsdName: bsdName, endExclusive: effective))
        try? fm.removeItem(at: finalPath)
        try fm.moveItem(at: partial, to: finalPath)
        try? fm.removeItem(at: logURL)
        progress?(1)
        return DumpResult(imagePath: finalPath.path, bytes: effective * 2048, fromCache: false)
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
