// DiscMirror.swift — 「盘 → 缓存镜像」这一段，以及它的字节获取接缝
//
// 为什么这一段要自己成一块（2026-12-06 架构评审候选 #1 / 票 #15）：
// 把一张真盘变成 xorriso 能读的稀疏镜像，难的地方全在**顺序**里（坑 30–35）：
// 读哪些区间 → 缓存名怎么算 → 算不算命中 → 磁盘空间够不够 → 分段取字节 → 间隙零填充 →
// 读不满算不算失败。这些决策原先散在两处：策略在 `DiscImage.dump`，取字节在
// `DiscImage.blockRead`。取字节那一半既测不到（要真盘）也换不掉，于是「读不满怎么办」
// 「缓存算不算命中」这类真正会咬人的分支只能靠真机复现。
// 现在取字节是接缝（`SectorReader`，两个适配器 = 真接缝：真盘直读 + selftest 的假源），
// 策略集中成一个入口（`DiscMirror.make`），顺序由 selftest 钉住，不需要光驱。
//
// 仍需真盘才能验的只有「假源造不出」的东西：EIO 卡内核 SCSI 重试、节点重枚举（ENOENT）、
// 驱动器自报容量把 readcd 钳死。见 AGENTS.md 坑 34/35 与票 #15 的真盘手测清单。

import Foundation

// MARK: - 字节获取接缝

/// 把一段扇区变成字节。**接缝的另一端是什么实现，`DiscMirror.make` 不关心。**
public protocol SectorReader {
    /// 读 [start, end) 扇区（2048B 单位）。遇到未写区 / 超时就在边界上停下，
    /// 返回实际读到的末端 `actualEnd`（可以 == start，即这段一个字节都读不出）。
    func read(_ start: Int64, _ end: Int64,
              progress: ((Double) -> Void)?) throws -> (data: Data, actualEnd: Int64)
}

/// 真盘适配器：直读块设备节点（`/dev/rdiskN`）。
/// 选它而不是 readcd：owner 权限即可、挂载态可读、无需 SCSI 独占；
/// readcd 会被驱动器自报容量钳死（open 盘只报首 session，后续 session 区间直接 0 字节，
/// 2026-12-04 实测，坑 35）。
/// 未写区的 EIO 会被内核 SCSI 重试卡数分钟 → 每块带超时（60s），超时按边界处理放弃该块
/// （后台线程滞留到内核超时自行结束，fd 不关避免复用竞态）；立即 EIO（重插后驱动未就绪）重试 2 次。
/// 设备节点可能正被重新枚举（cdrecord/readcd 的 SCSI 访问会触发，2026-12-04 实测）→ ENOENT 重试。
public struct RawNodeReader: SectorReader {
    public let path: String
    public let chunkSectors: Int64
    public let chunkTimeout: TimeInterval

    public init(path: String, chunkSectors: Int64 = 256, chunkTimeout: TimeInterval = 60) {
        self.path = path
        self.chunkSectors = chunkSectors
        self.chunkTimeout = chunkTimeout
    }

    public func read(_ start: Int64, _ end: Int64,
                     progress: ((Double) -> Void)?) throws -> (data: Data, actualEnd: Int64) {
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

    private func timedRead(fd: Int32, offset: Int64, count: Int, timeout: TimeInterval) -> ReadOutcome {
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
                    let n = Darwin.read(fd, base.advanced(by: total), count - total)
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
}

// MARK: - 盘 → 缓存镜像

/// 一张盘上已写区间的缓存镜像。入口只有一个：`make(node:tracks:capacityEnd:…)`。
public enum DiscMirror {

    /// 缓存与空间闸门（测试可把目录换到临时目录，真盘默认 `~/Library/Caches/dev.castburn`）。
    public struct Config {
        public var cacheDir: URL
        /// 剩余空间必须比镜像多出这一截才动手（真盘 dump 中途没空间 = 半张镜像）。
        public var margin: Int64

        public init(cacheDir: URL = DiscImage.cacheDirectory(), margin: Int64 = 256 * 1024 * 1024) {
            self.cacheDir = cacheDir
            self.margin = margin
        }
    }

    public struct Image {
        public let imagePath: String
        public let bytes: Int64
        public let fromCache: Bool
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
            let end = start == 0 ? DiscImage.effectiveEndSector(cdbow: start + len, drive: capacityEnd) : start + len
            if end > start { result.append((start, end)) }
        }
        return result
    }

    /// 缓存文件名：盘是只读介质，track 布局不变 ⇒ 内容不变（新追刻必然改变布局）。
    /// 区间按 track 起点/末端拼入名字（`0-320+93952-94384`），任何 track 变化都换名。
    public static func cacheFileName(node: DiscNode, ranges: [(start: Int64, end: Int64)]) -> String {
        let spec = ranges.map { "\($0.start)-\($0.end)" }.joined(separator: "+")
        return "disc-\(node.shortName)-\(spec).img"
    }

    /// 把盘上各 track 的数据弄成临时镜像（有缓存直接复用）。
    /// - Parameter reader: 字节来源；缺省 = 直读 `node.rawNode`（真盘）。selftest 传假源。
    /// - Parameter progress: 0…1，按已读扇区进度。
    public static func make(node: DiscNode,
                            tracks: [TrackInfo],
                            capacityEnd: Int64?,
                            reader: SectorReader? = nil,
                            config: Config = Config(),
                            progress: ((Double) -> Void)? = nil) throws -> Image {
        let ranges = blockRanges(tracks: tracks, capacityEnd: capacityEnd)
        guard !ranges.isEmpty else {
            throw EngineError.discReadFailed("读不出盘上已写长度（\(node.shortName) 的报告里没有有效 track）")
        }
        let fm = FileManager.default
        try fm.createDirectory(at: config.cacheDir, withIntermediateDirectories: true)

        let total = ranges.map { $0.end }.max() ?? 0
        let needed = total * 2048
        let final = config.cacheDir.appendingPathComponent(cacheFileName(node: node, ranges: ranges))
        if let size = (try? fm.attributesOfItem(atPath: final.path))?[.size] as? Int64, size == needed {
            progress?(1)
            return Image(imagePath: final.path, bytes: needed, fromCache: true)
        }
        try? fm.removeItem(at: final)

        guard let free = (try? fm.attributesOfFileSystem(forPath: config.cacheDir.path))?[.systemFreeSize] as? Int64 else {
            throw EngineError.discReadFailed("无法读取缓存目录磁盘空间: \(config.cacheDir.path)")
        }
        guard free > needed + config.margin else {
            throw EngineError.discReadFailed(
                "磁盘空间不足：临时镜像需要 \(byteText(needed))，可用 \(byteText(free))。"
                + "可清理 \(config.cacheDir.path)")
        }

        let bytes = reader ?? RawNodeReader(path: node.rawNode)
        var chunks: [(start: Int64, data: Data)] = []
        var read = Int64(0)
        for r in ranges {
            let span = r.end - r.start
            let r2 = try bytes.read(r.start, r.end) { p in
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

        let partial = config.cacheDir.appendingPathComponent(final.lastPathComponent + ".partial")
        try? fm.removeItem(at: partial)
        try assembleImage(chunks: chunks, totalSectors: total, dest: partial)
        try fm.moveItem(at: partial, to: final)
        progress?(1)
        return Image(imagePath: final.path, bytes: needed, fromCache: false)
    }

    /// 把各 track 数据块拼成完整布局镜像（间隙零填充，APFS 稀疏文件不占盘）。
    /// 总长按**计划**末端（max(end)）而不是实读末端：短读（驱动器钳制）也要留下可寻址的布局，
    /// 后续 session 的目录树才落在正确扇区上（坑 34/35）。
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

    private static func byteText(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }
}
