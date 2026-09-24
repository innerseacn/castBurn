// CDBOW.swift — DiscRecording.framework (CDBOW) 的 Swift 薄封装入口
//
// 设计约束：UI 与 CLI 不直接 import DiscRecording，只通过 CastBurnEngine 的
// 值类型 API（DiscStatus / DeviceInfo / BurnOperation）。本文件是唯一的框架触点。

import Foundation
import DiscRecording

/// CFString 常量 → String（CDBOW 头文件的键/值常量都是 extern CFStringRef）。
@inline(__always)
public func cdbowKey(_ cf: CFString) -> String {
    (cf as NSString) as String
}

/// 所有刻录设备（DRDevice.devices 返回非泛型 NSArray）。
func allDRDevices() -> [DRDevice] {
    (DRDevice.devices() as? [Any])?.compactMap { $0 as? DRDevice } ?? []
}

public enum EngineError: LocalizedError {
    case noWritableDevice
    case deviceGone
    case mediaNotPresent
    case mediaBlank(filesToWrite: Int)
    case mediaSealed
    case mediaUnsupported
    case cannotCreateFileObject(String)
    case cannotCreateTrack
    case burnFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noWritableDevice:
            return "没有可用的刻录设备"
        case .deviceGone:
            return "设备已消失"
        case .mediaNotPresent:
            return "光驱中没有盘"
        case .mediaBlank(let n):
            return "空白盘不能追刻（本次将写入 \(n) 个文件，属首次写入）"
        case .mediaSealed:
            return "盘已关闭，不能再写入"
        case .mediaUnsupported:
            return "介质类型不受支持"
        case .cannotCreateFileObject(let path):
            return "无法创建文件对象: \(path)"
        case .cannotCreateTrack:
            return "无法创建刻录轨道"
        case .burnFailed(let detail):
            return "刻录失败: \(detail)"
        }
    }
}

/// 设备快照（纯值类型）。
public struct DeviceInfo: Equatable, Sendable, CustomStringConvertible {
    public let bsdName: String?
    public let displayName: String
    public let writesCD: Bool
    public let writesDVD: Bool
    public let status: DiscStatus

    public var description: String {
        "\(displayName) [CD:\(writesCD ? "✓" : "—") DVD:\(writesDVD ? "✓" : "—")] \(status)"
    }
}

/// 单个 session/track 的内省信息（probe 用）。
public struct TrackInfo: Equatable, Sendable, CustomStringConvertible {
    public let sessionNumber: Int
    public let trackNumber: Int
    /// "closed" / "incomplete" / "reserved" / "invisible"
    public let trackType: String
    /// "audio" / "mode1data" / "dvddata" / ...
    public let sessionFormat: String
    public let startAddress: String?
    public let lengthSectors: Int64?
    public let packetSize: Int

    public var description: String {
        "S\(sessionNumber)T\(trackNumber) \(sessionFormat) \(trackType) start=\(startAddress ?? "?") len=\(lengthSectors.map(String.init) ?? "?")"
    }
}
