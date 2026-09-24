// DiscStatus.swift — 盘状态模型（纯值类型，可单测）

import Foundation

/// 盘状态分类。对应 GUI 主视图的五态展示（spec: docs/specs/castburn-v1.md）。
public struct DiscStatus: Equatable, Sendable, CustomStringConvertible {
    public enum Kind: Equatable, Sendable {
        /// 未检测到光驱
        case noDrive
        /// 光驱已连接，无盘
        case noMedia
        /// 空白可写盘（首 session 待写）
        case blank
        /// 已有数据 session 且仍可追刻
        case appendable
        /// 已有数据但已关闭（不接受写入）
        case sealed
        /// 音频盘（v0 不支持）
        case audio
        /// 其他无法识别的介质
        case unsupported
    }

    public var kind: Kind
    /// 介质类型原始值，如 "CD-R"、"DVD+R"
    public var mediaType: String?
    /// 已刻录 session 数
    public var sessionCount: Int
    /// 剩余扇区数（CDBOW mediaSpaceFree）
    public var freeSectors: Int64?
    /// 扇区字节数（来自 track info 的 packet size，缺省 2048）
    public var blockSize: Int

    public init(kind: Kind,
                mediaType: String? = nil,
                sessionCount: Int = 0,
                freeSectors: Int64? = nil,
                blockSize: Int = 2048) {
        self.kind = kind
        self.mediaType = mediaType
        self.sessionCount = sessionCount
        self.freeSectors = freeSectors
        self.blockSize = blockSize
    }

    public var freeBytes: Int64? {
        freeSectors.map { $0 * Int64(blockSize) }
    }

    /// 纯函数分类逻辑——从原始观测值推导状态，可单测。
    ///
    /// - Parameters:
    ///   - hasDrive: 存在可用的刻录设备
    ///   - mediaPresent: 盘在位
    ///   - mediaBlank: 空白盘
    ///   - mediaAppendable: 介质报告可追加（multi-session open）
    ///   - hasAudioSession: 任一 session 为音频格式
    ///   - sessionCount: 已刻录 session 数
    public static func classify(hasDrive: Bool,
                                mediaPresent: Bool,
                                mediaBlank: Bool,
                                mediaAppendable: Bool,
                                hasAudioSession: Bool,
                                sessionCount: Int) -> Kind {
        guard hasDrive else { return .noDrive }
        guard mediaPresent else { return .noMedia }
        // open multi-session 盘 CDBOW 会同时报 blank+appendable，
        // appendable+有 session 必须先于 blank 判断（真机实测 2026-07-16）。
        if hasAudioSession { return .audio }
        if mediaAppendable && sessionCount > 0 { return .appendable }
        if mediaBlank { return .blank }
        if mediaAppendable && sessionCount == 0 { return .blank }
        if sessionCount > 0 { return .sealed }
        return .unsupported
    }

    public var description: String {
        switch kind {
        case .noDrive:
            return "未检测到光驱"
        case .noMedia:
            return "光驱中无盘"
        case .blank:
            return "空白盘（\(mediaType ?? "可写盘")，可写入"
        case .appendable:
            let free = freeBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "?"
            return "\(mediaType ?? "数据盘") · 第 \(sessionCount + 1) 个 session 待写 · 剩余 \(free)"
        case .sealed:
            return "\(mediaType ?? "数据盘") · 已关闭（\(sessionCount) 个 session），不再接受写入"
        case .audio:
            return "音频盘（v0 不支持）"
        case .unsupported:
            return "不支持的介质"
        }
    }
}
