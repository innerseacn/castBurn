// CDBOW.swift — DiscRecording.framework (CDBOW) 的 Swift 薄封装入口
//
// 约束：GUI（Sources/castburn）不 import DiscRecording，只用 CastBurnEngine 的
// 值类型 API（DiscStatus / DeviceInfo / BurnOperation）。引擎内的 Burner / DiscProbe
// 与 castburn-probe 诊断 CLI 直接 import 框架；本文件提供共享工具（cdbowKey /
// DeviceInfo / EngineError），不是唯一触点。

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
    /// 路线 B：找不到外部 cdrtools（mkisofs / cdrecord）
    case routeBToolsMissing
    /// 路线 B：盘状态声称可追刻，但读不到下一 session 起始扇区
    case nextSessionUnknown
    /// 读盘：找不到 xorriso
    case xorrisoMissing
    /// 读盘：xorriso 读取失败（附输出尾部）
    case discReadFailed(String)
    /// 弹出：diskutil eject 失败（附输出尾部）
    case ejectFailed(String)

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
        case .routeBToolsMissing:
            return "未找到 cdrecord / mkisofs（请先 brew install cdrtools）"
        case .nextSessionUnknown:
            return "无法确定下一个 session 的起始位置（盘状态异常，可尝试重新插拔光盘）"
        case .xorrisoMissing:
            return "未找到 xorriso（读盘需要它，请先 brew install xorriso）"
        case .discReadFailed(let detail):
            return "读盘失败: \(detail)"
        case .ejectFailed(let detail):
            return "弹出失败: \(detail)"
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

    public init(bsdName: String?, displayName: String, writesCD: Bool, writesDVD: Bool, status: DiscStatus) {
        self.bsdName = bsdName
        self.displayName = displayName
        self.writesCD = writesCD
        self.writesDVD = writesDVD
        self.status = status
    }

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
    /// CDBOW 的 `DRTrackIsEmptyKey`：写盘上「预留但没写」的空 track 必须剔除，
    /// 否则其 lengthSectors = 剩余可写块数，start+len 会算出整盘容量（2026-10-19 实测）。
    public let isEmpty: Bool

    public init(sessionNumber: Int, trackNumber: Int, trackType: String, sessionFormat: String,
                startAddress: String?, lengthSectors: Int64?, packetSize: Int, isEmpty: Bool = false) {
        self.sessionNumber = sessionNumber
        self.trackNumber = trackNumber
        self.trackType = trackType
        self.sessionFormat = sessionFormat
        self.startAddress = startAddress
        self.lengthSectors = lengthSectors
        self.packetSize = packetSize
        self.isEmpty = isEmpty
    }

    public var description: String {
        "S\(sessionNumber)T\(trackNumber) \(sessionFormat) \(trackType) start=\(startAddress ?? "?") len=\(lengthSectors.map(String.init) ?? "?")"
    }
}
