// DiscImage.swift — 驱动器侧：SCSI 地址派生 + 自报容量探测（读真盘的前半段）
//
// 为什么需要这一层（2026-10-17 实测）：
//  1. Homebrew 的 xorriso 在 macOS 是 sg-dummy 编译（libburn 没有 Darwin MMC 后端）：
//     `xorriso -devices` 报 "No MMC transport adapter is present"，
//     任何 /dev/diskN 目标都被 `not MMC and -drive_class 'caution' '/dev'` 拒绝。
//     xorriso 在本机只能读**镜像文件**（stdio: 伪设备）。
//  2. /dev/diskN 是 root:operator 640，普通用户连 dd 都读不了（实测 Permission denied），
//     所以也不能用 `stdio:/dev/diskN` 绕过。
//  → 读真盘必须先弄出镜像文件。「读哪些区间、缓存、分段取字节、零填充拼装」在
//    `DiscMirror.swift`；这里只留驱动器侧的三件事：`dev=IODVDServices/N` 地址派生、
//    驱动器自报末端（readcd 1 扇区）、缓存目录。
//
// 地址：schily 工具在 macOS 用 `dev=IODVDServices/N`（N 是同类服务枚举序号，单光驱即 0；
// 多光驱时用 `cdrecord -inq` 的 INQUIRY 文本按显示名匹配）。探测结果进程内缓存。
// readcd 在这里只剩容量探测在用：整段 dump 会被驱动器自报容量钳死（坑 35），
// 真盘字节由 `RawNodeReader` 直读 /dev/rdiskN 分段取。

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
    /// 仍失败 → nil（调用方退回 CDBOW 的 track 长度；分段直读自己会在读不出来的地方停）。
    public static func driveCapacityEnd(devAddress: String, node: DiscNode) -> Int64? {
        guard let readcd = RouteB.tool("readcd") else { return nil }
        let fm = FileManager.default
        let dir = cacheDirectory()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let probe = dir.appendingPathComponent("capacity-probe.img")
        defer { try? fm.removeItem(at: probe) }
        let args = readcdArgs(devAddress: devAddress, image: probe.path, endExclusive: 1)
        for attempt in 1...2 {
            guard let r = try? runCaptured(readcd, args), r.status == 0 else {
                if attempt == 1, !DiscReader.mountedVolumes(bsdName: node.shortName).isEmpty {
                    try? DiscReader.unmountDisk(bsdName: node.shortName)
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
        throw EngineError.discReadFailed("找不到可用的 SCSI 设备地址（cdrecord -inq 探测全失败）——光驱是否已连接？若刚解挂过或拔插过光驱，请换 USB 口重插或重启（IODVDServices 设备节点丢失后，重插同一口可能唤不回来）")
    }






    // MARK: - 进程辅助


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

}
