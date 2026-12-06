// DiscSource.swift — 盘身份：同一个盘在 BSD 命名下的几种写法，以及「这是盘还是镜像」的判定
//
// 为什么要有这个类型：读盘/刻录链路上同一个东西有四种名字（`disk4` / `/dev/disk4` /
// `/dev/rdisk4` / `dev=IODVDServices/N`），历史上各处自己拼（`replacingOccurrences(of:"/dev/")`、
// `"/dev/rdisk" + strip("disk")`、`hasPrefix("/") ? $0 : "/dev/"+$0`），拼错就是坑。
// 而真正的坑在**判定顺序**（坑 30/32）：挂着的盘 `/dev/rdisk4` 是真实存在的节点，
// 先按 `fileExists` 放行就会把设备当镜像直接喂给 xorriso（brew xorriso 是 sg-dummy 编译 →
// `not MMC and -drive_class 'caution' '/dev'`）。所以判定做成纯函数、文件存在性注入进来，
// 顺序由 selftest 断言钉住，不靠注释。
//
// `dev=IODVDServices/N` 不在这里：那是 schily 适配器对同一个盘的另一个名字，靠
// `cdrecord -inq` 探测 + 进程内缓存（见 `DiscImage.address`），不是纯数据。

import Foundation

/// 一块盘在 BSD 命名下的身份。
public struct DiscNode: Equatable, Hashable, Sendable, CustomStringConvertible {
    /// 短名，如 `disk4`（CDBOW `bsdName`、设备列表里的写法）
    public let shortName: String

    /// 接受 `disk4` / `/dev/disk4` / `rdisk4` / `/dev/rdisk4`；
    /// 其他（镜像路径、`stdio:`、分片 `disk4s0`）返回 nil。
    public init?(rawName: String) {
        var s = rawName
        if s.hasPrefix("/dev/") { s = String(s.dropFirst("/dev/".count)) }
        guard s.range(of: "^r?disk[0-9]+$", options: .regularExpression) != nil else { return nil }
        shortName = s.hasPrefix("r") ? String(s.dropFirst()) : s
    }

    /// 块节点：diskutil（unmountDisk / eject）与 mount(8) 行里的形态。
    public var blockNode: String { "/dev/\(shortName)" }

    /// 原始设备：裸读已写区用（owner 权限即可、挂载态可读、无需 SCSI 独占，见 `RawNodeReader`）。
    public var rawNode: String { "/dev/r\(shortName)" }

    public var description: String { shortName }
}

/// 读盘 / 刻录的来源：镜像文件（xorriso 能直接读）还是光驱里的盘（必须先转镜像或直读原始节点）。
public enum DiscSource: Equatable, Sendable {
    case image(path: String)
    case drive(node: DiscNode)

    /// 把外部给的原始字符串判成镜像还是盘。
    /// **盘名判定必须先于 `fileExists`**（`/dev/rdisk4` 是真实存在的节点），
    /// 所以文件存在性做成参数：默认查真文件系统，selftest 注入恒真来钉住这个顺序。
    /// - Returns: nil = 既不是盘节点也不是镜像路径（既不存在也不是 `/` 开头）
    public static func classify(_ raw: String,
                                fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) })
        -> DiscSource? {
        if raw.hasPrefix("stdio:") { return .image(path: raw) }
        if let node = DiscNode(rawName: raw) { return .drive(node: node) }
        if fileExists(raw) { return .image(path: raw) }
        if raw.hasPrefix("/") { return .image(path: raw) }
        return nil
    }
}
