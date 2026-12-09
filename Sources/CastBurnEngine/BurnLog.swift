// BurnLog.swift — 刻录日志：一次烧录的全过程落盘成文件
//
// 背景：路线 B 的日志原先只留在内存（进程退出即丢），CDBOW 路线没有日志——
// 「刻盘静默失败」事后无从排查。现在每次烧录都写一个文件：
//   ~/Library/Logs/castBurn/burn-YYYYmmdd-HHMmmss.log（一次烧录一个文件，文件名 = 开始时间）。
// GUI「帮助 → 打开刻录日志」与 probe 的输出都指向最新日志。
// 日志文件创建失败时降级为 no-op——记日志的失败不能挡烧录。

import Foundation

public final class BurnLog {

    private let lock = NSLock()
    private var handle: FileHandle?
    private let timeFmt: DateFormatter

    /// nil = 日志已禁用（文件没建起来，log() 是 no-op）
    public private(set) var fileURL: URL?

    /// 日志目录：~/Library/Logs/castBurn
    public static func logDirectory() -> URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/castBurn", isDirectory: true)
    }

    /// 纯规矩：从文件名清单里挑最新一份日志（只认 `burn-*.log`；文件名带时间戳，字典序 = 时间序）。
    public static func latest(_ names: [String]) -> String? {
        names.filter { $0.hasPrefix("burn-") && $0.hasSuffix(".log") }.max()
    }

    /// 最新一份日志文件（nil = 还没有）。
    public static func latestURL() -> URL? {
        let dir = logDirectory()
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path),
              let name = latest(names) else { return nil }
        return dir.appendingPathComponent(name)
    }

    /// 一次烧录一份日志，文件名带开始时间。同名已存在（同秒重启）加 `-2` 后缀。
    /// 创建文件不抛错：失败则 fileURL = nil，log() 降级为 no-op。
    public init(directory: URL = BurnLog.logDirectory(), start: Date = Date()) {
        let stamp = DateFormatter.posixStamp(from: start)
        var url = directory.appendingPathComponent("burn-\(stamp).log")
        var n = 1
        while FileManager.default.fileExists(atPath: url.path) {
            n += 1
            url = directory.appendingPathComponent("burn-\(stamp)-\(n).log")
        }
        let time = DateFormatter()
        time.locale = Locale(identifier: "en_US_POSIX")
        time.dateFormat = "HH:mm:ss.SSS"
        self.timeFmt = time
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            self.handle = try FileHandle(forWritingTo: url)
            self.fileURL = url
        } catch {
            self.handle = nil
            self.fileURL = nil
        }
    }

    /// 带 `HH:mm:ss.SSS` 前缀写一行；多行文本原样写入。
    public func log(_ text: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let handle else { return }
        let line = timeFmt.string(from: Date()) + "  " + text + (text.hasSuffix("\n") ? "" : "\n")
        handle.write(Data(line.utf8))
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        try? handle?.close()
        handle = nil
    }

    deinit { close() }
}

extension DateFormatter {
    /// 文件名用的时间戳：`yyyyMMdd-HHmmss`（POSIX locale，避免本地化数字）。
    static func posixStamp(from date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        return fmt.string(from: date)
    }
}
