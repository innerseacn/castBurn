// DriveWatch.swift — 一轮轮询之后：界面该跟哪台设备、烧完该说什么
//
// 这两条规矩原先写在 GUI 的 `AppModel.refreshDevices()` / `tick()` 里（CastBurnApp.swift:61/107），
// 于是 94→171 项断言一条都碰不到它们：而「烧录中光驱重新枚举（disk4→disk5，节点变只读，
// DiscRecording 与 drutil 同时看不到设备）」正是坑 19/24/25 的现场，最该被钉住。
// 这里只放**纯规矩**：给一批设备快照与上一轮选中的设备，答出该选哪台、盘状态显示什么；
// 给一个烧录终态与适配器的诊断文本，答出给用户的那一行。谁去问 CDBOW、多久问一次，仍在 GUI。

import Foundation

public enum DriveWatch {
    /// 一轮快照后的界面决定：跟哪台设备（nil = 没有可用设备）+ 盘状态显示什么。
    public struct Selection: Equatable, Sendable {
        public let device: DeviceInfo?
        public let status: DiscStatus

        public init(device: DeviceInfo?, status: DiscStatus) {
            self.device = device
            self.status = status
        }
    }

    /// 选设备：上一轮那台还在就跟它；不在了先按**显示名**跟（光驱重枚举会换 BSD 节点，坑 19），
    /// 再不行退到第一台；一台都没有 → 无设备。
    ///
    /// - Parameters:
    ///   - devices: 本轮快照（`DiscProbe.devices()` 的产物）。
    ///   - previous: 上一轮选中的那台（nil = 还没有选中过）。
    public static func reconcile(devices: [DeviceInfo], previous: DeviceInfo?) -> Selection {
        guard !devices.isEmpty else {
            return Selection(device: nil, status: DiscStatus(kind: .noDrive))
        }
        let chosen = devices.first { previous != nil && $0.bsdName == previous!.bsdName && $0.bsdName != nil }
            ?? devices.first { previous != nil && $0.displayName == previous!.displayName }
            ?? devices.first
        return Selection(device: chosen, status: chosen?.status ?? DiscStatus(kind: .noDrive))
    }

    /// 烧录结束该给用户看的一行（`nil` = 还没结束）。诊断文本由适配器给（`statusSummary()`），
    /// 空诊断就不摆「原始状态」那块（GUI 早先的失败展示 bug 就是这么修的）。
    public static func outcome(_ progress: BurnProgress, statusSummary: String) -> BurnOutcome? {
        switch progress.state {
        case .done:
            return .succeeded("刻录完成")
        case .failed(let err):
            let extra = statusSummary.isEmpty ? "" : "\n── 原始状态 ──\n" + statusSummary
            return .failed("刻录失败：\(err)" + extra)
        default:
            return nil
        }
    }

    public enum BurnOutcome: Equatable, Sendable {
        case succeeded(String)
        case failed(String)

        /// 给用户的那一行（成功与失败都是它）。
        public var text: String {
            switch self {
            case .succeeded(let text), .failed(let text): return text
            }
        }
    }
}
